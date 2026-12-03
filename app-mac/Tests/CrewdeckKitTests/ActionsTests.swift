import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

// Acciones destructivas (R12): candado, cierre protegido, agrupación del Mecánico, hoja, Papelera y Terminal.
// Todo con fakes: nada toca la Papelera ni abre Terminal de verdad.

final class FakeTrasher: Trasher, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    private var failingPaths: Set<String> = []

    struct Failure: Error, LocalizedError { var errorDescription: String? { "sin permiso" } }

    var trashed: [URL] { lock.withLock { urls } }
    var failing: Set<String> {
        get { lock.withLock { failingPaths } }
        set { lock.withLock { failingPaths = newValue } }
    }

    func trash(_ url: URL) throws {
        lock.withLock { urls.append(url) }
        if failing.contains(url.path) { throw Failure() }
    }
}

final class FakeOpener: Opener, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    var failure: (any Error)?

    var opened: [URL] { lock.withLock { urls } }

    func open(_ url: URL) throws {
        lock.withLock { urls.append(url) }
        if let failure { throw failure }
    }
}

@Suite @MainActor struct ActionsLockTests {
    @Test func secondDestructiveIsRejectedWhileTheFirstHoldsTheLock() {
        let lock = DestructiveLock()
        #expect(lock.acquire("Barrendero"))
        #expect(!lock.acquire("Mecánico"))
        #expect(lock.holder == "Barrendero")
        #expect(lock.busyMessage().contains("Barrendero"))
        lock.release("Mecánico")  // quien no lo tiene no lo suelta
        #expect(lock.isBusy)
        lock.release("Barrendero")
        #expect(!lock.isBusy)
        #expect(lock.acquire("Mecánico"))
    }

    @Test func quitIsFreeWhenIdleAndAsksDuringAnAction() {
        let lock = DestructiveLock()
        var asked: [String] = []
        #expect(QuitGuard.shouldQuit(lock: lock) { asked.append($0); return false })
        #expect(asked.isEmpty)
        _ = lock.acquire("Barrendero")
        #expect(!QuitGuard.shouldQuit(lock: lock) { asked.append($0); return false })
        #expect(asked.count == 1 && asked[0].contains("Barrendero"))
        #expect(QuitGuard.shouldQuit(lock: lock) { _ in true })
    }
}

@Suite struct ActionsGroupingTests {
    private func previewItems(_ name: String) throws -> [ActionItem] {
        let url = FixtureRunner.fixturesRoot().appendingPathComponent("macos/\(name).json")
        let envelope = try Contract.decoder.decode(Envelope<ActionReport>.self, from: Data(contentsOf: url))
        return try #require(envelope.data).items
    }

    @Test func realOptimizeSampleGroupsByDetail() throws {
        let groups = OptimizeGrouping.groups(try previewItems("optimize"))
        #expect(groups.map(\.kind) == [.willApply, .attention, .unchanged, .skipped, .unavailable])
        #expect(groups.map(\.items.count) == [2, 1, 10, 4, 2])
        #expect(groups.map(\.kind.title) == ["Se aplicará", "Requiere atención", "Sin cambios", "Omitida", "No disponible"])
        #expect(groups[0].items.map(\.id) == ["cache_refresh", "prevent_network_dsstore"])
        #expect(groups[1].items.map(\.id) == ["launch_agents_cleanup"])
    }

    @Test func pendingWithoutDetailWillApplyAndUnknownDetailIsOther() throws {
        func item(_ id: String, status: String, detail: String?, privileges: Bool = false) throws -> ActionItem {
            let d = detail.map { "\"\($0)\"" } ?? "null"
            let json = "{\"id\":\"\(id)\",\"label\":\"x\",\"bytes\":null,\"count\":null,\"needs_privileges\":\(privileges),\"status\":\"\(status)\",\"detail\":\(d)}"
            return try Contract.decoder.decode(ActionItem.self, from: Data(json.utf8))
        }
        #expect(OptimizeGrouping.kind(of: try item("a", status: "pending", detail: nil)) == .willApply)
        #expect(OptimizeGrouping.kind(of: try item("b", status: "skipped", detail: "rareza")) == .other)
        #expect(OptimizeGrouping.kind(of: try item("c", status: "skipped", detail: "needs_privileges", privileges: true)) == .needsPrivileges)
    }

    @Test func cleanSheetSummarizesTheRealPreview() throws {
        let url = FixtureRunner.fixturesRoot().appendingPathComponent("macos/clean.json")
        let report = try #require(Contract.decoder.decode(Envelope<ActionReport>.self, from: Data(contentsOf: url)).data)
        let at = Date(timeIntervalSince1970: 1_000_000)
        let fresh = ConfirmSummary.clean(report, previewAt: at, now: at.addingTimeInterval(120))
        #expect(fresh.title == "¿Limpiar 36,4 GB?")
        #expect(fresh.confirmLabel == "Limpiar 36,4 GB")
        #expect(fresh.rows.count == 8)
        #expect(fresh.rows[0].title == "Archivos esenciales del usuario")
        #expect(fresh.skipped.map(\.title) == ["Sistema"])
        #expect(fresh.skipped[0].detail == ActionDetail.needsPrivilegesText)
        #expect(fresh.age == "Vista previa de hace 2 min.")
        #expect(fresh.warning.contains("vuelve a calcular"))
        let stale = ConfirmSummary.clean(report, previewAt: at, now: at.addingTimeInterval(31 * 60))
        #expect(stale.age?.contains("más de 30 minutos") == true)
    }

    @Test func optimizeSheetCountsOnlyWhatWillApply() throws {
        let url = FixtureRunner.fixturesRoot().appendingPathComponent("macos/optimize.json")
        let report = try #require(Contract.decoder.decode(Envelope<ActionReport>.self, from: Data(contentsOf: url)).data)
        let summary = ConfirmSummary.optimize(report, previewAt: nil, now: Date())
        #expect(summary.title == "¿Aplicar 2 tareas?")
        #expect(summary.rows.map(\.title) == ["Actualizar cachés del Finder", "Evitar .DS_Store en red"])
        #expect(summary.age == nil)
    }
}

@Suite @MainActor struct ActionsTrashTests {
    private func action(_ trasher: FakeTrasher, lock: DestructiveLock = DestructiveLock()) -> TrashAction {
        TrashAction(trasher: trasher, home: "/Users/test", lock: lock)
    }

    @Test func policyRefusesOutsideHomeHomeRootAndEscapes() throws {
        let policy = TrashPolicy(home: "/Users/test", root: "/Users/test/Downloads")
        try policy.check("/Users/test/Downloads/informe.pdf")
        try policy.check("/Users/test/Documents")
        #expect(throws: TrashRefusal.outsideHome) { try policy.check("/etc/hosts") }
        #expect(throws: TrashRefusal.outsideHome) { try policy.check("/") }
        #expect(throws: TrashRefusal.outsideHome) { try policy.check("/Users/other/file") }
        #expect(throws: TrashRefusal.outsideHome) { try policy.check("/Users/testing/file") }
        #expect(throws: TrashRefusal.outsideHome) { try policy.check("/Users/test/../other/file") }
        #expect(throws: TrashRefusal.outsideHome) { try policy.check("/Users/test/Downloads/../../../etc/passwd") }
        #expect(throws: TrashRefusal.isHome) { try policy.check("/Users/test") }
        #expect(throws: TrashRefusal.isHome) { try policy.check("/Users/test/") }
        #expect(throws: TrashRefusal.isAnalyzedRoot) { try policy.check("/Users/test/Downloads") }
        #expect(throws: TrashRefusal.isAnalyzedRoot) { try policy.check("/Users/test/downloads/") }
        #expect(throws: TrashRefusal.notAbsolute) { try policy.check("Downloads/x") }
        // Una carpeta que contiene a la analizada tampoco.
        let nested = TrashPolicy(home: "/Users/test", root: "/Users/test/Documents/Fotos")
        #expect(throws: TrashRefusal.isAnalyzedRoot) { try nested.check("/Users/test/Documents") }
    }

    @Test func policyRefusesLibraryExceptInsideCachesAndLogs() throws {
        let policy = TrashPolicy(home: "/Users/test", root: "/Users/test/Downloads")
        for path in [
            "/Users/test/Library", "/Users/test/Library/", "/Users/test/Library/Preferences/x.plist",
            "/Users/test/Library/Application Support/App", "/Users/test/Library/Keychains/login.keychain-db",
            "/Users/test/library/mail", "/Users/test/Library/Caches", "/Users/test/Library/Logs",
            "/Users/test/Library/CachesX/y", "/Users/test/Library/Logs/../Preferences/x",
            "/Users/test/Library/Caches/../Mail", "/Users/test/Documents/../Library/Mail",
        ] {
            #expect(throws: TrashRefusal.protectedLibrary, "\(path)") { try policy.check(path) }
        }
        try policy.check("/Users/test/Library/Caches/com.app")
        try policy.check("/Users/test/Library/Caches/com.app/blob")
        try policy.check("/Users/test/Library/Logs/DiagnosticReports/x.ips")
        try policy.check("/Users/test/Libraryfoo/x")
    }

    @Test func policyRefusesSymlinksIntoLibrary() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("crewdeck-trash-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let prefs = home.appendingPathComponent("Library/Preferences")
        let caches = home.appendingPathComponent("Library/Caches/app")
        let downloads = home.appendingPathComponent("Downloads")
        for dir in [prefs, caches, downloads] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        try fm.createSymbolicLink(at: downloads.appendingPathComponent("link"), withDestinationURL: prefs)
        try fm.createSymbolicLink(at: downloads.appendingPathComponent("lib"), withDestinationURL: home.appendingPathComponent("Library"))
        try fm.createSymbolicLink(at: downloads.appendingPathComponent("cachelink"), withDestinationURL: caches)
        let policy = TrashPolicy(home: home.path, root: downloads.path)
        // El enlace en sí, un camino que pasa por él y `..` tras el enlace.
        #expect(throws: TrashRefusal.protectedLibrary) { try policy.check(downloads.path + "/link") }
        #expect(throws: TrashRefusal.protectedLibrary) { try policy.check(downloads.path + "/link/x.plist") }
        #expect(throws: TrashRefusal.protectedLibrary) { try policy.check(downloads.path + "/lib/Mail") }
        #expect(throws: TrashRefusal.protectedLibrary) { try policy.check(downloads.path + "/link/../Mail") }
        // Un enlace hacia Caches es recuperable y se permite.
        try policy.check(downloads.path + "/cachelink/x")
    }

    @Test func refusedSelectionOpensNoSheetAndMovesNothing() async {
        let trasher = FakeTrasher()
        let trash = action(trasher)
        trash.request(items: [("/Users/test/Downloads/a", 10), ("/etc/hosts", 5)], root: "/Users/test/Downloads")
        #expect(trash.pending == nil)
        #expect(trash.notice?.severity == .warning)
        #expect(trash.notice?.hint == TrashRefusal.outsideHome.text)
        let moved = await trash.confirm()
        #expect(moved.isEmpty)
        #expect(trasher.trashed.isEmpty)
    }

    @Test func fakeTrasherMarksTheRowsOnConfirm() async {
        let trasher = FakeTrasher()
        let lock = DestructiveLock()
        let trash = action(trasher, lock: lock)
        let items = [("/Users/test/Downloads/a.pdf", 218_000), ("/Users/test/Downloads/b", 5_000_000)]
        trash.request(items: items, root: "/Users/test/Downloads")
        let pending = trash.pending
        #expect(pending?.summary.title == "¿Mover a la Papelera?")
        #expect(pending?.summary.rows.map(\.detail) == ["~/Downloads/a.pdf", "~/Downloads/b"])
        #expect(pending?.summary.total == "2 elementos · 5,2 MB")
        #expect(pending?.summary.warning == "Se pueden recuperar desde la Papelera.")
        #expect(trasher.trashed.isEmpty)  // la hoja sola no mueve nada
        let moved = await trash.confirm()
        #expect(moved == ["/Users/test/Downloads/a.pdf", "/Users/test/Downloads/b"])
        #expect(trash.moved == moved)
        #expect(trasher.trashed.map(\.path) == items.map(\.0))
        #expect(trash.pending == nil)
        #expect(!lock.isBusy)
        #expect(trash.notice?.message.contains("2 elementos movidos") == true)
    }

    @Test func aFailingItemIsReportedAndTheRestStillMove() async {
        let trasher = FakeTrasher()
        trasher.failing = ["/Users/test/Downloads/b"]
        let trash = action(trasher)
        trash.request(items: [("/Users/test/Downloads/a", 1), ("/Users/test/Downloads/b", 2)], root: "/Users/test/Downloads")
        let moved = await trash.confirm()
        #expect(moved == ["/Users/test/Downloads/a"])
        #expect(trash.failures["/Users/test/Downloads/b"] == "sin permiso")
        #expect(trash.notice?.severity == .danger)
    }

    @Test func trashIsRejectedWhileAnotherDestructiveRuns() async {
        let trasher = FakeTrasher()
        let lock = DestructiveLock()
        _ = lock.acquire("Barrendero")
        let trash = action(trasher, lock: lock)
        trash.request(items: [("/Users/test/Downloads/a", 1)], root: "/Users/test/Downloads")
        let moved = await trash.confirm()
        #expect(moved.isEmpty)
        #expect(trasher.trashed.isEmpty)
        #expect(trash.notice?.message.contains("Barrendero") == true)
        #expect(lock.holder == "Barrendero")
    }
}

@Suite struct ActionsTerminalTests {
    private static let helper = "/Applications/Crewdeck.app/Contents/Helpers/crewdeck"

    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-c5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func writesTheExactCommandFileAndHandsItToTheOpener() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let opener = FakeOpener()
        let launcher = TerminalLauncher(opener: opener, locate: { URL(fileURLWithPath: Self.helper) }, directory: dir)
        let file = try launcher.launch()
        #expect(opener.opened == [file])
        #expect(file.deletingLastPathComponent().path == dir.path)
        #expect(file.pathExtension == "command")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text == "#!/bin/bash\nrm -f -- \"$0\"\nexec '/Applications/Crewdeck.app/Contents/Helpers/crewdeck' software\n")
        #expect(!text.contains("--json"))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }

    @Test func theCommandFileDeletesItselfWhenItRuns() throws {
        // Se ejecuta el script generado, pero con un ayudante de prueba (`/usr/bin/true`), nunca el `crewdeck` real.
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let launcher = TerminalLauncher(opener: FakeOpener(), locate: { URL(fileURLWithPath: "/usr/bin/true") }, directory: dir)
        let file = try launcher.launch()
        #expect(FileManager.default.fileExists(atPath: file.path))
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/bash")
        shell.arguments = [file.path]
        try shell.run()
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func pathsWithSpacesAndQuotesStayInsideTheQuotes() {
        let nasty = "/tmp/My Apps/it's \"x\" $(touch pwn) `id`/crewdeck"
        #expect(TerminalLauncher.script(helper: nasty)
            == "#!/bin/bash\nrm -f -- \"$0\"\nexec '/tmp/My Apps/it'\\''s \"x\" $(touch pwn) `id`/crewdeck' software\n")
    }

    @Test func theShellReadsTheQuotedPathBackUnchanged() throws {
        // No ejecuta el .command: pide a `sh` que imprima la ruta ya citada y comprueba que no se interpretó nada.
        for path in ["/tmp/a b/c", "/tmp/it's", "/tmp/\"q\" $HOME `id` $(id); echo hacked", "/tmp/\\n/\\\\"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "printf %s \(TerminalLauncher.quote(path))"]
            let out = Pipe()
            process.standardOutput = out
            try process.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            #expect(String(decoding: data, as: UTF8.self) == path)
        }
    }

    @Test func failureToOpenRemovesTheFileAndReports() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let opener = FakeOpener()
        struct Boom: Error {}
        opener.failure = Boom()
        let launcher = TerminalLauncher(opener: opener, locate: { URL(fileURLWithPath: Self.helper) }, directory: dir)
        #expect(throws: TerminalError.self) { try launcher.launch() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func missingCrewdeckIsAnErrorAndOpensNothing() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let opener = FakeOpener()
        let launcher = TerminalLauncher(
            opener: opener, locate: { throw BridgeError.binaryNotFound(searched: ["/x"]) }, directory: dir)
        #expect(throws: BridgeError.binaryNotFound(searched: ["/x"])) { try launcher.launch() }
        #expect(opener.opened.isEmpty)
    }
}
