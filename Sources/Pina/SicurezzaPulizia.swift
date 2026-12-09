import Foundation

/// Identità della cartella scelta per questa analisi: non persiste nomi o UUID di dischi personali.
struct AmbitoPulizia: Hashable {
    let radice: String
    private let dispositivo: dev_t
    private let inode: ino_t
    private let uuid: String?

    init?(_ percorso: String) {
        guard Self.senzaLink(percorso) else { return nil }
        var st = stat()
        guard lstat(percorso, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { return nil }
        radice = percorso
        dispositivo = st.st_dev
        inode = st.st_ino
        uuid = try? URL(fileURLWithPath: percorso).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }

    var valido: Bool {
        var st = stat()
        return Self.senzaLink(radice) && lstat(radice, &st) == 0 && st.st_dev == dispositivo && st.st_ino == inode
            && (try? URL(fileURLWithPath: radice).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) == uuid
    }

    func contiene(_ percorso: String) -> Bool {
        var st = stat()
        return valido && percorso.hasPrefix(radice + "/") && Self.senzaLink(percorso)
            && lstat(percorso, &st) == 0 && st.st_dev == dispositivo
    }

    static func senzaLink(_ percorso: String) -> Bool {
        guard percorso.hasPrefix("/"), Sistema.percorsoSemplice(percorso) else { return false }
        var p = percorso
        while p != "/" {
            var st = stat()
            guard lstat(p, &st) == 0, st.st_mode & S_IFMT != S_IFLNK else { return false }
            p = (p as NSString).deletingLastPathComponent
        }
        return true
    }
}

enum SicurezzaPulizia {
    /// Il nome da solo non dimostra che la cartella sia rigenerabile.
    static func motivoProgetto(_ percorso: String) -> String? {
        let fm = FileManager.default
        let padre = (percorso as NSString).deletingLastPathComponent
        let nome = (percorso as NSString).lastPathComponent
        func file(_ nome: String) -> Bool {
            let p = padre + "/" + nome
            var st = stat()
            return lstat(p, &st) == 0 && st.st_mode & S_IFMT == S_IFREG && fm.isReadableFile(atPath: p)
        }
        if nome == "vendor" {
            guard file("composer.json"), file("composer.lock") else { return "manifest o lockfile Composer assente" }
        } else {
            guard file("package.json") else { return "manifest del progetto assente" }
            if nome == "node_modules" {
                guard ["package-lock.json", "npm-shrinkwrap.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", "bun.lockb"].contains(where: file) else { return "lockfile assente" }
            } else {
                guard [".next", ".turbo", ".parcel-cache", ".nuxt", ".svelte-kit", ".astro"].contains(nome) || nome.hasPrefix(".next-") else { return "cartella non riconosciuta" }
                if nome.hasPrefix(".next") {
                    guard ["BUILD_ID", "build-manifest.json", "routes-manifest.json", "server", "cache"].contains(where: { fm.fileExists(atPath: percorso + "/" + $0) }) else { return "build Next non riconosciuta" }
                }
            }
        }
        // Con Git assente/non leggibile non possiamo escludere file sorgente versionati.
        let repo = git(["-C", padre, "rev-parse", "--is-inside-work-tree"])
        guard repo.codice == 0, repo.uscita.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else { return "repository Git non verificabile" }
        let tracciati = git(["--literal-pathspecs", "-C", padre, "ls-files", "--cached", "-z", "--", nome])
        guard tracciati.codice == 0, tracciati.uscita.isEmpty else { return "contiene file versionati o Git non verificabile" }
        return nil
    }

    /// Il .git/config di un progetto (magari su un disco esterno) è scritto da altri e può far eseguire
    /// comandi a git, per esempio con core.fsmonitor. Le opzioni da riga di comando vincono sul config
    /// del repository; config di sistema e globale non si leggono; git non scrive lock nell'indice.
    static func git(_ argomenti: [String]) -> (codice: Int32, uscita: String) {
        let sicure = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.untrackedCache=false",
                      "-c", "protocol.allow=never", "-c", "core.sshCommand=false", "-c", "credential.helper="]
        return Sistema.esegui("/usr/bin/git", sicure + argomenti, ambiente: [
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_OPTIONAL_LOCKS": "0",
            "GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/usr/bin/false",
        ])
    }

    /// File aperti sotto la cartella. `-w` toglie gli avvisi su altri volumi (per esempio un backup
    /// di rete montato), che finirebbero negli errori e farebbero saltare ogni voce; gli errori veri restano.
    static func motivoFileAperti(_ percorso: String, secondi: TimeInterval = 60) -> String? {
        let r = Sistema.esegui("/usr/sbin/lsof", ["-nP", "-w", "+D", percorso], secondi: secondi)
        if r.scaduto { return "controllo dei file aperti scaduto: un disco non risponde" }
        if !r.uscita.isEmpty { return "file in uso: chiudi le app che usano il progetto" }
        guard r.codice == 1, r.errori.isEmpty else { return "controllo dei file aperti non riuscito" }
        return nil
    }

    /// Controllo completo prima della rimozione: niente sottovolumi o errori di lettura ignorati.
    static func motivoAlbero(_ percorso: String) -> String? {
        var st = stat()
        guard lstat(percorso, &st) == 0, let c = strdup(percorso) else { return "cartella non accessibile" }
        defer { free(c) }
        var argomenti: [UnsafeMutablePointer<CChar>?] = [c, nil]
        guard let fts = fts_open(&argomenti, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else { return "cartella non leggibile" }
        defer { fts_close(fts) }
        while let e = fts_read(fts) {
            let info = Int32(e.pointee.fts_info)
            if [FTS_ERR, FTS_DNR, FTS_NS, FTS_DC].contains(info) { return "albero non interamente leggibile" }
            if let s = e.pointee.fts_statp?.pointee, s.st_dev != st.st_dev { return "contiene un altro volume" }
        }
        return nil
    }
}
