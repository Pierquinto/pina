import SwiftUI
import AppKit

// MARK: - Monitor

/// Lo stato vivo del Mac, condiviso tra la finestra e la barra dei menu.
/// Le letture veloci (pressione, RAM, swap, disco) girano con un timer; l'elenco delle app,
/// più costoso, si aggiorna solo quando qualcuno lo sta guardando.
@MainActor
final class Monitor: ObservableObject {
    struct Lettura {
        var disco = Sistema.disco()
        var pressione = Sistema.pressioneRAM()
        var swap = Sistema.swapUsato()
        var ram = Sistema.ramUsata()

        /// Le variazioni minime non meritano un ridisegno.
        func simile(a l: Lettura) -> Bool {
            pressione == l.pressione && abs(ram - l.ram) < 32 << 20 && abs(swap - l.swap) < 32 << 20
                && abs(disco.libero - l.disco.libero) < 64 << 20
        }
    }

    struct AppAttiva: Identifiable {
        let id: pid_t
        let nome: String
        let icona: NSImage?
        let byte: Int64
        let app: NSRunningApplication
        /// Aperta ma senza nessuna finestra, nemmeno minimizzata o su un'altra scrivania:
        /// il caso tipico di un'app lasciata aperta dopo averne chiuso le finestre.
        let senzaFinestre: Bool
    }

    /// Quello che mostra la barra dei menu. Sta in un oggetto a parte e cambia di rado,
    /// così l'icona non si ridisegna a ogni lettura.
    final class Spia: ObservableObject {
        @Published var percentuale = 0
        @Published var critico = false
    }

    let spia = Spia()
    @Published private(set) var lettura = Lettura()
    @Published private(set) var pesi: [Sistema.Peso] = []
    @Published private(set) var attive: [AppAttiva] = []
    @Published var messaggio: String?
    @Published var lavoro = false
    /// Scelta delle app da chiudere per liberare RAM: nel pannello e nella finestra.
    @Published var confermaLibera = false
    @Published var confermaFinestra = false
    @Published var daChiudere: Set<pid_t> = []

    /// La finestra principale e il pannello della barra dei menu: finché nessuno dei due
    /// è a schermo, i numeri di dettaglio non si aggiornano e non ridisegnano niente.
    weak var finestra: NSWindow?
    weak var pannello: NSWindow?
    private var timer: Timer?
    private var aSchermo: Bool {
        finestra?.occlusionState.contains(.visible) == true || pannello?.isVisible == true
    }

    init() {
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.leggi() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        segnala(lettura)
    }

    var percentualeRAM: Int { Self.percentuale(lettura) }
    private static func percentuale(_ l: Lettura) -> Int { Int((Double(l.ram) / Double(max(Sistema.ramTotale, 1)) * 100).rounded()) }

    private func segnala(_ l: Lettura) {
        let percentuale = Self.percentuale(l), critico = l.pressione >= 4 || l.disco.libero < 5 << 30
        if spia.percentuale != percentuale { spia.percentuale = percentuale }
        if spia.critico != critico { spia.critico = critico }
    }
    var testoPressione: String { [1: "normale", 2: "elevata", 4: "critica"][lettura.pressione] ?? "n/d" }
    var colorePressione: Color { [1: Color.abrasivo, 2: .orange, 4: .red][lettura.pressione] ?? .secondary }
    var coloreDisco: Color { lettura.disco.libero < 5 << 30 ? .red : lettura.disco.libero < 40 << 30 ? .orange : .abrasivo }
    /// Le app sopra i 150 MB, per la Panoramica.
    var pesanti: [Sistema.Peso] { Array(pesi.filter { $0.byte > 150 << 20 }.prefix(8)) }

    func leggi() {
        let nuova = Lettura()
        segnala(nuova)
        if aSchermo, !nuova.simile(a: lettura) { lettura = nuova }
    }

    /// Letture veloci subito, elenco delle app appena pronto.
    func aggiorna() {
        lettura = Lettura()
        segnala(lettura)
        Task.detached(priority: .userInitiated) {
            let pesi = Sistema.memoriaApp()
            await MainActor.run { self.imposta(pesi) }
        }
    }

    private func imposta(_ nuovi: [Sistema.Peso]) {
        pesi = nuovi
        let perPercorso = Dictionary(nuovi.compactMap { p in p.percorso.map { ($0, p.byte) } }, uniquingKeysWith: +)
        let mie = Bundle.main.bundleIdentifier
        let conFinestre = Self.pidConFinestre()
        attive = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != mie && $0.bundleIdentifier != "com.apple.finder" }
            .compactMap { r in
                guard let nome = r.localizedName else { return nil }
                let byte = r.bundleURL.flatMap { perPercorso[$0.path] } ?? 0
                return AppAttiva(id: r.processIdentifier, nome: nome, icona: r.icon, byte: byte, app: r,
                                 senzaFinestre: !r.isActive && !conFinestre.contains(r.processIdentifier))
            }
            .sorted { $0.byte > $1.byte }
    }

    /// Chiusura normale: l'app può chiedere di salvare i documenti aperti.
    func chiudi(_ a: AppAttiva) {
        a.app.terminate()
        messaggio = "Chiesto a \(a.nome) di chiudersi."
        Task { try? await Task.sleep(for: .seconds(2)); aggiorna() }
    }

    /// I processi che hanno almeno una finestra vera, anche minimizzata o su un'altra scrivania.
    /// Proprietario e dimensioni delle finestre si leggono senza permessi di registrazione dello schermo.
    static func pidConFinestre() -> Set<pid_t> {
        let lista = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var pid = Set<pid_t>()
        for w in lista where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let p = w[kCGWindowOwnerPID as String] as? Int,
                  let d = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: d), r.width >= 100, r.height >= 100 else { continue }
            pid.insert(pid_t(p))
        }
        return pid
    }

    /// Le app che vale la pena chiudere per liberare RAM: sopra i 100 MB, dalla più pesante.
    var candidate: [AppAttiva] { attive.filter { $0.byte >= 100 << 20 } }
    var senzaFinestre: [AppAttiva] { candidate.filter(\.senzaFinestre) }
    var totaleScelte: Int64 { candidate.filter { daChiudere.contains($0.id) }.reduce(0) { $0 + $1.byte } }

    /// Propone la scelta: di partenza sono spuntate solo le app senza finestre.
    func preparaLibera() {
        daChiudere = Set(senzaFinestre.map(\.id))
        messaggio = nil
        confermaLibera = true
    }

    /// Libera RAM chiudendo le app scelte, nel modo normale: chi ha documenti non salvati lo chiede.
    /// macOS non lascia liberare la memoria di un'app senza chiuderla, e senza password non serve altro.
    func liberaRAM(_ scelte: [AppAttiva]) async {
        confermaLibera = false
        guard !scelte.isEmpty, !lavoro else { return }
        lavoro = true
        let pressione = Sistema.pressioneRAM()
        for a in scelte { a.app.terminate() }
        // Si aspetta che si chiudano davvero, fino a 10 secondi.
        for _ in 0..<20 where scelte.contains(where: { !$0.app.isTerminated }) {
            try? await Task.sleep(for: .milliseconds(500))
        }
        let rimaste = scelte.filter { !$0.app.isTerminated }
        let chiuse = scelte.filter(\.app.isTerminated)
        // Il totale in uso prima e dopo non dice niente: con la pressione alta macOS riassegna subito
        // la memoria liberata alle altre app. Il dato vero è quanta ne occupavano le app chiuse.
        var testo = chiuse.isEmpty ? "Nessuna app chiusa." :
            "Chiuse \(chiuse.count) app: restituiti \(Sistema.formatoRAM(chiuse.reduce(0) { $0 + $1.byte })) di memoria."
        if !chiuse.isEmpty, pressione >= 2 {
            testo += " Con la pressione alta macOS li passa subito alle altre app, quindi il totale in uso scende poco."
        }
        if !rimaste.isEmpty {
            testo += " Ancora aperte, forse chiedono di salvare: " + rimaste.map(\.nome).joined(separator: ", ") + "."
        }
        messaggio = testo
        lavoro = false
        daChiudere = []
        aggiorna()
    }
}

/// La scelta delle app da chiudere, con quanto libera ciascuna.
struct SceltaApp: View {
    @ObservedObject var m: Monitor
    var compatta = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(m.candidate) { a in
                Toggle(isOn: Binding(get: { m.daChiudere.contains(a.id) },
                                     set: { if $0 { m.daChiudere.insert(a.id) } else { m.daChiudere.remove(a.id) } })) {
                    HStack(spacing: 6) {
                        if let i = a.icona { Image(nsImage: i).resizable().frame(width: compatta ? 16 : 20, height: compatta ? 16 : 20) }
                        Text(a.nome).lineLimit(1)
                        if a.senzaFinestre { Text("senza finestre").font(.caption2).foregroundStyle(.secondary) }
                        Spacer()
                        Text(Sistema.formatoRAM(a.byte)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(compatta ? .caption : .body)
                }
            }
        }
    }
}

// MARK: - Barra dei menu

struct EtichettaMenu: View {
    @ObservedObject var spia: Monitor.Spia
    var body: some View {
        Image(systemName: spia.critico ? "exclamationmark.triangle.fill" : "bubbles.and.sparkles")
        Text("\(spia.percentuale)%")
    }
}

struct Barra: View {
    let valore: Double
    let colore: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(colore).frame(width: max(6, g.size.width * min(max(valore, 0), 1)))
            }
        }
        .frame(height: 6)
    }
}

/// Il pannello che si apre dall'icona: stato in breve e due azioni rapide,
/// liberare memoria e liberare spazio, senza aprire la finestra.
struct PannelloMenu: View {
    @ObservedObject var m: Monitor
    @ObservedObject var p: StatoPulizia
    @ObservedObject var radice: StatoRadice
    @ObservedObject var aggiornamenti: Aggiornamenti
    @ObservedObject var aiutante: Aiutante
    @Environment(\.openWindow) private var apriFinestra

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if aggiornamenti.nuova != nil {
                AvvisoAggiornamento(a: aggiornamenti)
                Divider()
            }
            memoria
            Divider()
            disco
            Divider()
            HStack {
                Button("Apri Pina") { apri(nil) }
                Spacer()
                Button("Esci") { NSApp.terminate(nil) }
            }
            .buttonStyle(.link)
        }
        .padding(14)
        .frame(width: 320)
        .tint(Color.pina)
        .background(Aggancio { m.pannello = $0 })
        .onAppear { rinfresca() }
        // onAppear vale per la prima apertura; le successive si riconoscono dalla finestra che torna attiva.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { n in
            if let f = n.object as? NSWindow, f === m.pannello { rinfresca() }
        }
    }

    /// A ogni apertura: dati freschi e nessuna conferma rimasta a metà.
    func rinfresca() {
        p.confermaRapida = false
        m.confermaLibera = false
        aiutante.proposta = false
        aiutante.aggiorna()
        m.aggiorna()
        Task { await p.analizzaSeServe() }
    }

    // MARK: Memoria

    @ViewBuilder var memoria: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Memoria", systemImage: "memorychip").font(.headline)
                Spacer()
                Text("pressione \(m.testoPressione)").font(.caption).foregroundStyle(m.colorePressione)
            }
            Barra(valore: Double(m.lettura.ram) / Double(max(Sistema.ramTotale, 1)), colore: m.colorePressione)
            Text("\(Sistema.formatoRAM(m.lettura.ram)) di \(Sistema.formatoRAM(Sistema.ramTotale)) in uso · swap \(Sistema.formatoRAM(m.lettura.swap))")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if m.confermaLibera {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Quali app chiudere?").font(.callout.bold())
                    ScrollView { SceltaApp(m: m, compatta: true) }.frame(maxHeight: 150)
                    Text("Si chiudono normalmente: se hanno documenti non salvati te lo chiedono.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Annulla") { m.confermaLibera = false }.keyboardShortcut(.cancelAction)
                        Button(m.daChiudere.isEmpty ? "Chiudi" : "Chiudi e libera \(Sistema.formatoRAM(m.totaleScelte))") {
                            Task { await m.liberaRAM(m.candidate.filter { m.daChiudere.contains($0.id) }) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(m.daChiudere.isEmpty)
                    }
                }
            } else {
                ForEach(m.attive.filter { $0.byte > 0 }.prefix(3)) { a in
                    HStack(spacing: 8) {
                        if let i = a.icona { Image(nsImage: i).resizable().frame(width: 18, height: 18) }
                        Text(a.nome).lineLimit(1)
                        Spacer()
                        Text(Sistema.formatoRAM(a.byte)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Button("Chiudi") { m.chiudi(a) }.controlSize(.small)
                    }
                }
                ControlliAiutante(a: aiutante, compatta: true)
                HStack {
                    Button { m.preparaLibera() } label: {
                        Label(m.lavoro ? "Chiudo…" : "Chiudi app…", systemImage: "xmark.circle")
                    }
                    .buttonStyle(.link).controlSize(.small)
                    .disabled(m.lavoro || m.candidate.isEmpty)
                    Spacer()
                    if !m.senzaFinestre.isEmpty {
                        Text("\(m.senzaFinestre.count) aperte senza finestre").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let t = m.messaggio { Text(t).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    // MARK: Disco

    @ViewBuilder var disco: some View {
        let d = m.lettura.disco
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Disco", systemImage: "internaldrive").font(.headline)
                Spacer()
                Text("\(Sistema.formato(d.libero)) liberi").font(.caption).foregroundStyle(m.coloreDisco).monospacedDigit()
            }
            Barra(valore: 1 - Double(d.libero) / Double(max(d.totale, 1)), colore: m.coloreDisco)
            if p.lavoro {
                ProgressView(value: p.progresso)
                Text("Pulizia in corso… liberati \(Sistema.formato(p.liberati))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else if p.confermaRapida {
                conferma
            } else {
                HStack {
                    if p.analisi && p.categorie.isEmpty {
                        ProgressView().controlSize(.small)
                        Text("Misuro le cache…").font(.caption).foregroundStyle(.secondary)
                    } else if p.pulibiliRapide.isEmpty {
                        Text(p.ambito != nil ? "Disco esterno selezionato: apri Dettagli." : (p.esito ?? "Niente da pulire.")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Sistema.formato(p.recuperabileRapido)) recuperabili").monospacedDigit()
                            Text(p.esito ?? "\(p.pulibiliRapide.count) tra cache e build").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Dettagli") { apri(.pulizia) }.buttonStyle(.link).controlSize(.small)
                    Button("Pulisci…") { p.confermaRapida = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(p.pulibiliRapide.isEmpty || p.analisi)
                }
            }
        }
    }

    /// Niente si elimina senza aver mostrato i percorsi esatti, anche da qui.
    @ViewBuilder var conferma: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Eliminare \(p.pulibiliRapide.count) elementi (\(Sistema.formato(p.recuperabileRapido)))?").font(.callout.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(p.pulibiliRapide) { v in
                        HStack {
                            Text(v.dettaglio == v.titolo ? v.titolo : "\(v.titolo) · \(v.dettaglio)").lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(Sistema.formato(v.byte)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }
            }
            .frame(maxHeight: 130)
            Text("Sono cache e cartelle di build: si ricreano da sole. L'eliminazione è definitiva, non passa dal Cestino.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Annulla") { p.confermaRapida = false }.keyboardShortcut(.cancelAction)
                Button("Elimina", role: .destructive) { Task { await p.puliziaRapida() } }
                    .buttonStyle(.borderedProminent).tint(.red)
            }
        }
    }

    /// Porta in primo piano la finestra principale, riaprendola se era stata chiusa.
    func apri(_ sezione: Sezione?) {
        if let sezione { radice.sezione = sezione }
        NSApp.activate(ignoringOtherApps: true)
        if let f = radice.finestra, f.isVisible || f.isMiniaturized {
            if f.isMiniaturized { f.deminiaturize(nil) }
            f.makeKeyAndOrderFront(nil)
        } else {
            apriFinestra(id: PinaApp.finestra)
        }
    }
}

/// Dice a chi serve in quale finestra AppKit si trova una vista SwiftUI.
struct Aggancio: NSViewRepresentable {
    let trovata: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { Vista(trovata) }
    func updateNSView(_ vista: NSView, context: Context) {}

    final class Vista: NSView {
        let trovata: (NSWindow) -> Void
        init(_ trovata: @escaping (NSWindow) -> Void) { self.trovata = trovata; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { if let window { trovata(window) } }
    }
}
