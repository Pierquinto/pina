import XCTest
@testable import Pina

final class PuliziaTests: XCTestCase {
    var root: String!
    override func setUpWithError() throws {
        root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/PinaTests-" + UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        XCTAssertEqual(Sistema.esegui("/usr/bin/git", ["init", "-q", root]).codice, 0)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: root) }
    func file(_ p: String, _ data: String = "{}") throws {
        let url = URL(fileURLWithPath: root + "/" + p)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(data.utf8).write(to: url)
    }
    func testTrackedBuildAndMissingManifestAreExcluded() throws {
        try file(".next-test/cache/a")
        XCTAssertNotNil(SicurezzaPulizia.motivoProgetto(root + "/.next-test"))
        try file("package.json")
        XCTAssertNil(SicurezzaPulizia.motivoProgetto(root + "/.next-test"))
        XCTAssertEqual(Sistema.esegui("/usr/bin/git", ["-C", root, "add", ".next-test"]).codice, 0)
        XCTAssertNotNil(SicurezzaPulizia.motivoProgetto(root + "/.next-test"))
    }
    func testDependenciesNeedLockAndVendorNeedsComposer() throws {
        try file("package.json")
        try file("node_modules/example/index.js")
        XCTAssertNotNil(SicurezzaPulizia.motivoProgetto(root + "/node_modules"))
        try file("pnpm-lock.yaml")
        XCTAssertNil(SicurezzaPulizia.motivoProgetto(root + "/node_modules"))
        try file("vendor/view.php")
        XCTAssertNotNil(SicurezzaPulizia.motivoProgetto(root + "/vendor"))
    }
    func testScopeRejectsSiblingSymlinkAndReplacedRoot() throws {
        let scope = try XCTUnwrap(AmbitoPulizia(root))
        try file("child/a")
        XCTAssertTrue(scope.contiene(root + "/child"))
        XCTAssertFalse(scope.contiene(root + "-other/child"))
        try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: root + "/child")
        XCTAssertFalse(scope.contiene(root + "/link"))
        let moved = root + "-old"
        try FileManager.default.moveItem(atPath: root, toPath: moved)
        defer { try? FileManager.default.removeItem(atPath: moved) }
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        XCTAssertFalse(scope.valido)
    }
    func testDiscoveryAndCleanupRecheckGit() throws {
        try file("package.json")
        try file(".next-preview/cache/a")
        try file(".next-source/readme")
        let scope = try XCTUnwrap(AmbitoPulizia(root))
        let items = Catalogo.buildProgetti(ambito: scope)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(Sistema.esegui("/usr/bin/git", ["-C", root, "add", ".next-preview"]).codice, 0)
        XCTAssertNotNil(Catalogo.pulisci(item) { _ in }.motivo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/.next-preview/cache/a"))
    }
    func testCleanupPreservesSymlinkDestinationAndSource() throws {
        try file("package.json")
        try file("source.txt", "keep")
        try file(".next/cache/a", "generated")
        try FileManager.default.createSymbolicLink(atPath: root + "/.next/link", withDestinationPath: root + "/source.txt")
        let scope = try XCTUnwrap(AmbitoPulizia(root))
        let item = try XCTUnwrap(Catalogo.buildProgetti(ambito: scope).first)
        let result = Catalogo.pulisci(item) { _ in }
        XCTAssertNil(result.motivo)
        XCTAssertEqual(result.falliti, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/.next"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/source.txt"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/package.json"))
    }
    func testRepositoryConfigCannotRunCommands() throws {
        try file("package.json")
        try file(".next/cache/a")
        let segno = root + "-eseguito"
        let script = root + "-fsmonitor.sh"
        try Data("#!/bin/sh\ntouch '\(segno)'\n".utf8).write(to: URL(fileURLWithPath: script))
        defer { try? FileManager.default.removeItem(atPath: script); try? FileManager.default.removeItem(atPath: segno) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        XCTAssertEqual(Sistema.esegui("/usr/bin/git", ["-C", root, "config", "core.fsmonitor", script]).codice, 0)
        XCTAssertNil(SicurezzaPulizia.motivoProgetto(root + "/.next"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: segno))
    }
    func testCommandTimeoutAndSeparateErrors() {
        let inizio = Date()
        let lento = Sistema.esegui("/bin/sleep", ["30"], secondi: 0.5)
        XCTAssertTrue(lento.scaduto)
        XCTAssertLessThan(Date().timeIntervalSince(inizio), 5)
        let r = Sistema.esegui("/bin/sh", ["-c", "echo out; echo warn >&2; exit 1"], secondi: 5)
        XCTAssertFalse(r.scaduto)
        XCTAssertEqual(r.codice, 1)
        XCTAssertEqual(r.uscita, "out\n")
        XCTAssertEqual(r.errori, "warn\n")
    }
    func testNoOpenFilesPassesCheck() throws {
        try file(".next/cache/a")
        XCTAssertNil(SicurezzaPulizia.motivoFileAperti(root + "/.next"))
    }
    func testOpenFileBlocksCleanup() throws {
        try file("package.json")
        try file(".next/cache/a")
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: root + "/.next/cache/a"))
        defer { try? handle.close() }
        let scope = try XCTUnwrap(AmbitoPulizia(root))
        let item = try XCTUnwrap(Catalogo.buildProgetti(ambito: scope).first)
        XCTAssertNotNil(Catalogo.pulisci(item) { _ in }.motivo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/.next/cache/a"))
    }
}
