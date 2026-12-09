import SwiftUI
import AppKit
import ServiceManagement

/// Stesso protocollo dell'aiutante (Sources/PinaAiutante): i due devono restare uguali.
@objc(PinaAiutanteProtocollo) protocol ProtocolloAiutante {
    func segnalaMemoriaBassa(_ risposta: @escaping (Bool, String) -> Void)
    func versione(_ risposta: @escaping (String) -> Void)
}

/// L'aiutante di sistema: si installa una volta (macOS chiede la password in Impostazioni),
/// poi chiede alle app aperte di liberare memoria con un clic, senza altre password.
@MainActor
final class Aiutante: ObservableObject {
    enum Stato: Equatable { case assente, daApprovare, attivo, nonDisponibile(String) }

    @Published private(set) var stato: Stato = .assente
    @Published private(set) var lavoro = false
    @Published var esito: String?
    /// Spiegazione mostrata prima di installare.
    @Published var proposta = false

    private let etichetta = (Bundle.main.bundleIdentifier ?? "app.pina.mac") + ".aiutante"
    private var servizio: SMAppService { SMAppService.daemon(plistName: etichetta + ".plist") }

    init() { aggiorna() }

    func aggiorna() {
        // Le build firmate solo in locale non possono avere un aiutante: lui rifiuterebbe di partire.
        guard Self.firmataDaSviluppatore else { stato = .nonDisponibile("serve una build firmata con Developer ID"); return }
        // Senza vincolo di avvio, chi può scrivere nell'app potrebbe sostituire l'aiutante e farlo girare come root.
        guard Self.conVincoloDiAvvio(etichetta) else { stato = .nonDisponibile("aiutante senza vincolo di avvio, ricompila con build.sh"); return }
        switch servizio.status {
        case .enabled: stato = .attivo
        case .requiresApproval: stato = .daApprovare
        case .notFound: stato = .nonDisponibile("aiutante non trovato nell'app")
        default: stato = .assente
        }
    }

    func installa() {
        proposta = false
        do { try servizio.register() } catch {
            // La prima volta register() fallisce per definizione: manca il permesso, che dà l'utente.
        }
        aggiorna()
        if stato == .daApprovare { SMAppService.openSystemSettingsLoginItems() }
        if case .nonDisponibile(let m) = stato { esito = "Non installato: \(m)." }
    }

    func rimuovi() async {
        try? await servizio.unregister()
        aggiorna()
        esito = stato == .assente ? "Aiutante rimosso." : nil
    }

    /// Chiede alle app di liberare memoria e misura quanta ne restituiscono davvero.
    func libera() async {
        aggiorna()
        guard stato == .attivo, !lavoro else { return }
        lavoro = true
        esito = nil
        let prima = await Task.detached { Sistema.memoriaApp() }.value
        let (ok, messaggio) = await chiama()
        // Il tempo alle app di rispondere e al sistema di riprendersi la memoria.
        try? await Task.sleep(for: .seconds(2))
        let dopo = await Task.detached { Sistema.memoriaApp() }.value
        lavoro = false
        guard ok else { esito = "Non riuscito: \(messaggio)."; return }
        esito = Self.resoconto(prima: prima, dopo: dopo)
    }

    /// Quanto hanno restituito le app presenti sia prima sia dopo, con le tre che hanno dato di più.
    nonisolated static func resoconto(prima: [Sistema.Peso], dopo: [Sistema.Peso]) -> String {
        let ora = Dictionary(dopo.map { ($0.id, $0.byte) }, uniquingKeysWith: +)
        let cali = prima.compactMap { p -> (String, Int64)? in
            guard let d = ora[p.id], p.byte > d else { return nil }
            return (p.nome, p.byte - d)
        }.sorted { $0.1 > $1.1 }
        let totale = cali.reduce(0) { $0 + $1.1 }
        guard totale >= 50 << 20 else { return "Le app aperte non avevano molta memoria da restituire." }
        let primi = cali.prefix(3).map { "\($0.0) \(Sistema.formatoRAM($0.1))" }.joined(separator: ", ")
        return "Le app hanno restituito \(Sistema.formatoRAM(totale)) (\(primi))."
    }

    private func chiama() async -> (Bool, String) {
        let c = NSXPCConnection(machServiceName: etichetta, options: .privileged)
        c.remoteObjectInterface = NSXPCInterface(with: ProtocolloAiutante.self)
        c.resume()
        defer { c.invalidate() }
        return await withCheckedContinuation { cont in
            let una = Una()
            let proxy = c.remoteObjectProxyWithErrorHandler { e in
                una.fai { cont.resume(returning: (false, "aiutante non raggiungibile (\(e.localizedDescription))")) }
            } as? ProtocolloAiutante
            guard let proxy else { una.fai { cont.resume(returning: (false, "aiutante non raggiungibile")) }; return }
            proxy.segnalaMemoriaBassa { ok, m in una.fai { cont.resume(returning: (ok, m)) } }
        }
    }

    /// Una continuation si riprende una volta sola, anche se arrivano sia la risposta sia l'errore.
    private final class Una: @unchecked Sendable {
        private let l = NSLock(); private var fatto = false
        func fai(_ f: () -> Void) { l.lock(); defer { l.unlock() }; if !fatto { fatto = true; f() } }
    }

    /// Vero se l'app è firmata con un certificato di sviluppatore (ha un team), non solo in locale.
    static let firmataDaSviluppatore: Bool = {
        var statico: SecStaticCode?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &statico) == errSecSuccess, let statico else { return false }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(statico, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any] else { return false }
        return info[kSecCodeInfoTeamIdentifier as String] != nil
    }()

    /// Vero se il plist dell'aiutante dentro l'app chiede a launchd di avviare solo l'eseguibile del nostro team.
    nonisolated static func conVincoloDiAvvio(_ etichetta: String, app: URL = Bundle.main.bundleURL) -> Bool {
        let url = app.appendingPathComponent("Contents/Library/LaunchDaemons/\(etichetta).plist")
        guard let dati = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: dati, format: nil) as? [String: Any],
              let vincolo = plist["SpawnConstraint"] as? [String: Any] else { return false }
        return (vincolo["team-identifier"] as? String)?.isEmpty == false && vincolo["signing-identifier"] as? String == etichetta
    }
}

/// Il pulsante principale per la RAM, con la spiegazione prima dell'installazione.
struct ControlliAiutante: View {
    @ObservedObject var a: Aiutante
    var compatta = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if a.proposta {
                Text("Per liberare la RAM delle app aperte Pina installa un piccolo aiutante di sistema. macOS ti chiede la password una volta, in Impostazioni di Sistema; poi basta un clic.")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                Text("L'aiutante segnala alle app che la memoria scarseggia: browser e app come Slack o Claude svuotano le loro cache. Non chiude app e non tocca file.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Annulla") { a.proposta = false }
                    Button("Installa") { a.installa() }.buttonStyle(.borderedProminent)
                }
            } else {
                switch a.stato {
                case .attivo:
                    Button { Task { await a.libera() } } label: {
                        Label(a.lavoro ? "Libero…" : "Libera RAM", systemImage: "wind")
                    }
                    .buttonStyle(.borderedProminent).disabled(a.lavoro)
                case .daApprovare:
                    Button { SMAppService.openSystemSettingsLoginItems() } label: { Label("Attiva l'aiutante", systemImage: "lock.open") }
                    Text("In Impostazioni di Sistema → Elementi login, consenti Pina in background.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .assente:
                    Button { a.proposta = true } label: { Label("Libera RAM…", systemImage: "wind") }
                        .buttonStyle(.borderedProminent)
                case .nonDisponibile(let m):
                    Label("Libera RAM non disponibile: \(m)", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let e = a.esito { Text(e).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
        // Al ritorno da Impostazioni di Sistema lo stato è cambiato.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in a.aggiorna() }
    }
}
