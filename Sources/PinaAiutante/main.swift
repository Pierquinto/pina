import Foundation
import Security

// L'aiutante di sistema di Pina. Gira come root, avviato da launchd solo quando Pina lo chiama,
// e sa fare una cosa sola: segnalare per pochi secondi "memoria in esaurimento" a tutte le app,
// come fa lo strumento di sistema memory_pressure. Le app scritte bene (browser, app Electron)
// rispondono svuotando le loro cache. Non uccide processi, non tocca file, non accetta comandi.
//
// Accetta connessioni solo dall'app che lo contiene, firmata dallo stesso sviluppatore.
// Se non è firmato con un Developer ID, non parte.

@objc(PinaAiutanteProtocollo) protocol Protocollo {
    func segnalaMemoriaBassa(_ risposta: @escaping (Bool, String) -> Void)
    func versione(_ risposta: @escaping (String) -> Void)
}

/// L'app che contiene questo eseguibile: .../Pina.app/Contents/MacOS/PinaAiutante
let app = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
guard let idApp = Bundle(url: app)?.bundleIdentifier else { exit(1) }
let etichetta = idApp + ".aiutante"

/// Il team che ha firmato questo eseguibile: chi si collega deve avere lo stesso.
func team() -> String? {
    var codice: SecCode?
    guard SecCodeCopySelf([], &codice) == errSecSuccess, let codice else { return nil }
    var statico: SecStaticCode?
    guard SecCodeCopyStaticCode(codice, [], &statico) == errSecSuccess, let statico else { return nil }
    var info: CFDictionary?
    guard SecCodeCopySigningInformation(statico, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let info = info as? [String: Any] else { return nil }
    return info[kSecCodeInfoTeamIdentifier as String] as? String
}
guard let team = team(), team.allSatisfy({ $0.isLetter || $0.isNumber }) else { exit(1) }
let requisito = "identifier \"\(idApp)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""

final class Servizio: NSObject, NSXPCListenerDelegate, Protocollo {
    private let coda = DispatchQueue(label: "aiutante")
    private var ultima = Date.distantPast
    private var ultimoUso = Date()

    func listener(_ l: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: Protocollo.self)
        c.exportedObject = self
        c.resume()
        return true
    }

    func segnalaMemoriaBassa(_ risposta: @escaping (Bool, String) -> Void) {
        coda.async {
            self.ultimoUso = Date()
            // Una volta ogni 30 secondi basta: più spesso non servirebbe e disturberebbe le app.
            guard Date().timeIntervalSince(self.ultima) > 30 else { risposta(false, "appena fatto, riprova tra poco"); return }
            self.ultima = Date()
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/memory_pressure")
            p.arguments = ["-S", "-l", "warn", "-s", "8"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { risposta(false, "memory_pressure non si avvia"); return }
            p.waitUntilExit()
            self.ultimoUso = Date()
            risposta(p.terminationStatus == 0, p.terminationStatus == 0 ? "ok" : "memory_pressure ha restituito \(p.terminationStatus)")
        }
    }

    func versione(_ risposta: @escaping (String) -> Void) {
        risposta(Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
    }

    /// Nessun processo root resta in giro: dopo un minuto senza richieste esce, launchd lo riavvia alla prossima.
    func esciSeInattivo() {
        coda.asyncAfter(deadline: .now() + 20) {
            if Date().timeIntervalSince(self.ultimoUso) > 60 { exit(0) }
            self.esciSeInattivo()
        }
    }
}

let servizio = Servizio()
let ascolto = NSXPCListener(machServiceName: etichetta)
ascolto.setConnectionCodeSigningRequirement(requisito)
ascolto.delegate = servizio
ascolto.resume()
servizio.esciSeInattivo()
RunLoop.main.run()
