import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

// MARK: Dobles de prueba: nunca el `crewdeck` real, ni la Papelera real, ni TCC.

/// `crewdeck` programado: devuelve lo que la prueba dicta y apunta las órdenes que recibió.
final class U5Runner: CrewdeckRunning, @unchecked Sendable {
    var leftovers: @Sendable () async throws -> SoftwareLeftovers
    var uninstall: @Sendable () async throws -> (SoftwareUninstall, Int32)
    private let lock = NSLock()
    private var recorded: [Command] = []
    private var cancelledFlag = false

    var calls: [Command] { lock.withLock { recorded } }
    var cancelled: Bool { lock.withLock { cancelledFlag } }

    init(
        leftovers: @escaping @Sendable () async throws -> SoftwareLeftovers = { try u5Leftovers() },
        uninstall: @escaping @Sendable () async throws -> (SoftwareUninstall, Int32) = { (try u5Uninstall(), 0) }
    ) {
        self.leftovers = leftovers
        self.uninstall = uninstall
    }

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        lock.withLock { recorded.append(command) }
        switch command {
        case .softwareLeftovers:
            return Outcome(data: try await leftovers() as! T, exitCode: 0)
        case .softwareUninstall:
            let (report, code) = try await uninstall()
            return Outcome(data: report as! T, exitCode: code)
        default:
            throw BridgeError.launchFailed("orden inesperada \(command)")
        }
    }

    func cancel(_ command: Command) async { lock.withLock { cancelledFlag = true } }

    /// Espera hasta que se pida cancelar y entonces falla como lo hace el puente.
    func hangUntilCancelled() async throws -> (SoftwareUninstall, Int32) {
        while !cancelled { try await Task.sleep(for: .milliseconds(10)) }
        throw BridgeError.cancelled
    }
}

struct U5Detector: DiskAccessDetecting {
    let value: DiskAccess
    func detect() -> DiskAccess { value }
}

final class U5Restorer: Restoring, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [(from: String, to: String)] = []
    var failing: Set<String> = []

    var restored: [(from: String, to: String)] { lock.withLock { log } }

    func restore(from trash: URL, to original: URL) throws {
        if failing.contains(original.path) { throw RestoreError.destinationExists }
        lock.withLock { log.append((trash.path, original.path)) }
    }
}

func u5JSON(_ name: String) throws -> Data {
    try Data(contentsOf: FixtureRunner.fixturesRoot().appendingPathComponent("macos/\(name).json"))
}

/// Cuerpo `data` de una muestra del contrato.
func u5Data<T: Decodable & Sendable>(_ name: String, as type: T.Type) throws -> T {
    try Contract.decoder.decode(Envelope<T>.self, from: u5JSON(name)).data!
}

func u5Leftovers() throws -> SoftwareLeftovers { try u5Data("software-leftovers", as: SoftwareLeftovers.self) }
func u5Uninstall() throws -> SoftwareUninstall { try u5Data("software-uninstall", as: SoftwareUninstall.self) }

/// Informe con los restos que se pidan: `(ruta, confianza, marcado, tamaño)`.
func u5Leftovers2(
    running: Bool = false, cask: Bool = false, items: [(String, String, Bool, Int)]
) throws -> SoftwareLeftovers {
    let rows = items.map {
        "{\"path\":\"\($0.0)\",\"size_bytes\":\($0.3),\"category\":\"caches\",\"confidence\":\"\($0.1)\",\"preselected\":\($0.2)}"
    }.joined(separator: ",")
    let brew =
        cask
        ? "{\"token\":\"foo\",\"path\":\"/opt/homebrew/Caskroom/foo\",\"uninstall_command\":\"brew uninstall --cask foo\"}" : "null"
    let json = """
        {"app":{"bundle_id":"com.acme.foo","name":"Foo","path":"/Applications/Foo.app","size_bytes":1000,"running":\(running)},
         "leftovers":[\(rows)],"excluded":[],"homebrew_cask":\(brew),"receipts":[],"preselected_bytes":0}
        """
    return try Contract.decoder.decode(SoftwareLeftovers.self, from: Data(json.utf8))
}

func u5UninstallReport(items: [(path: String, role: String, status: String, trash: String?, detail: String?)], freed: Int) throws
    -> SoftwareUninstall
{
    let rows = items.map {
        let trash = $0.trash.map { "\"\($0)\"" } ?? "null"
        let detail = $0.detail.map { "\"\($0)\"" } ?? "null"
        return
            "{\"path\":\"\($0.path)\",\"role\":\"\($0.role)\",\"confidence\":null,\"category\":null,\"size_bytes\":10,\"status\":\"\($0.status)\",\"trash_path\":\(trash),\"detail\":\(detail)}"
    }.joined(separator: ",")
    let json = """
        {"mode":"applied","app":{"bundle_id":"com.acme.foo","name":"Foo","path":"/Applications/Foo.app","size_bytes":1000,"running":false},
         "items":[\(rows)],"freed_bytes":\(freed),"homebrew_cask":null}
        """
    return try Contract.decoder.decode(SoftwareUninstall.self, from: Data(json.utf8))
}

let fooHome = "/Users/user"

func u5Target(bundle: String = "com.acme.foo", source: String = "App") -> UninstallTarget {
    UninstallTarget(
        name: "Foo", source: source,
        app: AppRef(path: "/Applications/Foo.app", bundleId: bundle, version: "2.1", displayName: "Foo"))
}

@MainActor func makeFlow(
    _ runner: any CrewdeckRunning, access: DiskAccess = .granted, lock: DestructiveLock = DestructiveLock(),
    restorer: any Restoring = U5Restorer()
) -> UninstallFlow {
    let defaults = UserDefaults(suiteName: "crewdeck-u5-\(UUID().uuidString)")!
    return UninstallFlow(
        runner: runner, lock: lock, restorer: restorer, home: fooHome, detector: U5Detector(value: access),
        memory: DiskAccessMemory(defaults: defaults))
}

// MARK: Pruebas del flujo

@Suite @MainActor struct UninstallFlowTests {
    @Test func defaultSelectionIsExactAndProbableAndNeverShared() async throws {
        let flow = makeFlow(FixtureRunner(platform: "macos"))
        await flow.begin(u5Target())
        #expect(flow.phase == .review && flow.error == nil)
        let leftovers = try #require(flow.leftovers)
        #expect(leftovers.leftovers.count == 5)
        // exacta (1) + probable (2) marcados; los 2 compartidos de `Google` no.
        #expect(flow.selection.count == 3)
        for item in leftovers.leftovers {
            #expect(flow.isSelected(item.path) == (item.confidence != .compartido), "\(item.path)")
        }
        #expect(flow.groups.map(\.confidence) == [.exacta, .probable, .compartido])
        #expect(flow.selectedBytes == 1071 + 1_956_412 + 6_189_589)
        #expect(flow.totalBytes == 3_076_635_908 + flow.selectedBytes)
    }

    @Test func aSharedItemIsNeverCheckedEvenIfTheReportSaysSo() async throws {
        let report = try u5Leftovers2(items: [
            ("/Users/user/Library/Caches/com.acme.foo", "exacta", true, 10),
            ("/Users/user/Library/Application Support/Acme", "compartido", true, 99),
        ])
        let flow = makeFlow(U5Runner(leftovers: { report }))
        await flow.begin(u5Target())
        #expect(flow.selection == ["/Users/user/Library/Caches/com.acme.foo"])
    }

    @Test func sharedCanBeCheckedByHandAndIsCountedAndWarned() async throws {
        let flow = makeFlow(FixtureRunner(platform: "macos"))
        await flow.begin(u5Target())
        flow.setGroup(.compartido, selected: true)
        #expect(flow.selection.count == 5 && flow.selectedSharedCount == 2)
        flow.setGroup(.compartido, selected: false)
        flow.toggle("/Users/user/Library/Preferences/com.google.android.studio.plist")
        #expect(flow.selection.count == 2 && flow.selectedSharedCount == 0)
    }

    @Test func aRunningAppBlocksUninstallUntilItIsClosed() async throws {
        let running = try u5Leftovers2(running: true, items: [("/Users/user/Library/Caches/com.acme.foo", "exacta", true, 10)])
        let closed = try u5Leftovers2(items: [("/Users/user/Library/Caches/com.acme.foo", "exacta", true, 10)])
        let state = U5Box(running)
        let runner = U5Runner(leftovers: { state.value })
        let flow = makeFlow(runner)
        await flow.begin(u5Target())
        flow.confirmText = "DESINSTALAR"
        #expect(flow.appIsRunning && !flow.canConfirm)
        #expect(flow.blockers.contains { $0.contains("abierta") })
        await flow.confirm()
        #expect(runner.calls.allSatisfy { if case .softwareUninstall = $0 { false } else { true } })
        #expect(flow.phase == .review)
        // El usuario cierra la app y vuelve a comprobar: ya se puede.
        state.value = closed
        await flow.recheck()
        #expect(!flow.appIsRunning && flow.canConfirm)
    }

    @Test func theConfirmationPhraseIsRequiredLiterally() async throws {
        let runner = U5Runner()
        let flow = makeFlow(runner)
        await flow.begin(u5Target())
        for wrong in ["", "desinstalar", "DESINSTALAR ", "SI"] {
            flow.confirmText = wrong
            #expect(!flow.canConfirm, "«\(wrong)»")
        }
        await flow.confirm()
        #expect(runner.calls.count == 1)  // solo la lectura de restos
        flow.confirmText = "DESINSTALAR"
        #expect(flow.canConfirm)
    }

    @Test func confirmRunsUninstallWithTheCheckedItemsAndThePhrase() async throws {
        let runner = U5Runner()
        let flow = makeFlow(runner)
        var finished = 0
        flow.onFinished = { finished += 1 }
        await flow.begin(u5Target())
        flow.toggle("/Users/user/Library/Caches/Google/AndroidStudio2025.1.2")  // desmarca uno
        flow.confirmText = "DESINSTALAR"
        await flow.confirm()
        let last = try #require(runner.calls.last)
        #expect(
            last.arguments == [
                "--json", "software", "uninstall", "/Applications/Foo.app", "--items",
                "/Users/user/Library/Preferences/com.google.android.studio.plist",
                "/Users/user/Library/Application Support/Google/AndroidStudio2025.1.2",
                "--apply", "--confirm", "DESINSTALAR", "--finder-auth",
            ])
        #expect(flow.phase == .result)
        #expect(flow.outcome?.moved.count == 4 && flow.outcome?.isComplete == true)
        #expect(flow.outcome?.freedBytes == 3_084_782_580)
        #expect(finished == 1)
        #expect(!flow.lock.isBusy)
    }

    @Test func aPartialResultListsTheFailureAndOnlyCountsWhatMoved() async throws {
        let partial = try u5UninstallReport(
            items: [
                ("/Applications/Foo.app", "app", "done", "/Users/user/.Trash/Foo.app", nil),
                ("/Users/user/Library/Caches/com.acme.foo", "leftover", "failed", nil, "sin permiso para moverlo a la Papelera"),
                ("/Users/user/Library/Logs/Foo", "leftover", "skipped", nil, "ya no existe"),
            ], freed: 1000)
        let runner = U5Runner(uninstall: { (partial, 1) })
        let flow = makeFlow(runner)
        await flow.begin(u5Target())
        flow.confirmText = "DESINSTALAR"
        await flow.confirm()
        let outcome = try #require(flow.outcome)
        #expect(flow.phase == .result && !outcome.isComplete)
        #expect(outcome.moved.map(\.path) == ["/Applications/Foo.app"])
        #expect(outcome.failed.first?.detail == "sin permiso para moverlo a la Papelera")
        #expect(outcome.skipped.count == 1 && outcome.freedBytes == 1000)
        #expect(flow.canUndo)
    }

    @Test func needsPrivilegesShowsTheExactReasonAndNeverCallsItSudo() async throws {
        let runner = U5Runner(uninstall: {
            throw BridgeError.cli(
                kind: "needs_privileges", message: "sin permiso para mover «Foo.app» a la Papelera (Operation not permitted)",
                exitCode: 3)
        })
        let flow = makeFlow(runner)
        await flow.begin(u5Target())
        flow.confirmText = "DESINSTALAR"
        await flow.confirm()
        #expect(flow.phase == .review && flow.outcome == nil)
        let error = try #require(flow.error)
        #expect(error.message.contains("Operation not permitted"))
        #expect(error.hint?.contains("contraseña de administrador") == true)
        #expect(error.hint?.contains("Automatización") == true)
        #expect(error.hint?.contains("nunca usa sudo") == true)
        #expect(!flow.lock.isBusy)
    }

    @Test func withoutDiskAccessItExplainsAndDoesNotReadOrApply() async throws {
        let runner = U5Runner()
        let flow = makeFlow(runner, access: .denied)
        await flow.begin(u5Target())
        flow.confirmText = "DESINSTALAR"
        #expect(flow.needsDiskAccess && flow.diskAdvice == .ask && flow.leftovers == nil)
        #expect(!flow.canConfirm && flow.blockers.contains { $0.contains("Acceso total") })
        await flow.confirm()
        #expect(runner.calls.isEmpty)
        // Ya lo dio antes pero macOS lo olvidó: se explica cómo repararlo.
        let defaults = UserDefaults(suiteName: "crewdeck-u5-\(UUID().uuidString)")!
        let memory = DiskAccessMemory(defaults: defaults)
        memory.claimGranted()
        let repair = UninstallFlow(
            runner: runner, lock: DestructiveLock(), home: fooHome, detector: U5Detector(value: .denied), memory: memory)
        await repair.begin(u5Target())
        #expect(repair.diskAdvice == .repair && runner.calls.isEmpty)
    }

    @Test func aHelperWithoutAccessBlocksToo() async throws {
        let runner = U5Runner()
        let flow = makeFlow(runner, access: .granted)
        flow.helperAccess = { .denied }
        await flow.begin(u5Target())
        #expect(flow.diskAdvice == .repairHelper && runner.calls.isEmpty)
    }

    @Test func anUnknownProbeStillTriesBecauseTheCoreRefusesWithoutMovingAnything() async throws {
        let runner = U5Runner()
        let flow = makeFlow(runner, access: .unknown)
        await flow.begin(u5Target())
        #expect(!flow.needsDiskAccess && flow.leftovers != nil)
    }

    @Test func aProtectedAppIsNeverReadNorApplied() async throws {
        let runner = U5Runner()
        let flow = makeFlow(runner)
        await flow.begin(u5Target(bundle: "com.apple.iWork.Numbers"))
        flow.confirmText = "DESINSTALAR"
        await flow.confirm()
        #expect(runner.calls.isEmpty && !flow.canConfirm)
        #expect(flow.error?.message.contains("Apple") == true)
    }

    @Test func coreRefusalsAreExplained() async throws {
        let protected = U5Runner(leftovers: {
            throw BridgeError.cli(kind: "app_protected", message: "las apps de Apple no se desinstalan", exitCode: 10)
        })
        let flow = makeFlow(protected)
        await flow.begin(u5Target())
        #expect(flow.error?.severity == .warning && flow.leftovers == nil && !flow.canConfirm)

        let changed = U5Runner(uninstall: { throw BridgeError.cli(kind: "usage", message: "ruta fuera de la lista", exitCode: 2) })
        let second = makeFlow(changed)
        await second.begin(u5Target())
        second.confirmText = "DESINSTALAR"
        await second.confirm()
        #expect(second.phase == .review)
        #expect(second.error?.message.contains("cambió") == true)
    }

    @Test func aBusyLockStopsTheApply() async throws {
        let lock = DestructiveLock()
        let runner = U5Runner()
        let flow = makeFlow(runner, lock: lock)
        await flow.begin(u5Target())
        flow.confirmText = "DESINSTALAR"
        _ = lock.acquire("Barrendero")
        #expect(!flow.canConfirm && flow.blockers.contains { $0.contains("Barrendero") })
        await flow.confirm()
        #expect(runner.calls.count == 1 && lock.holder == "Barrendero")
    }

    @Test func cancellingStopsTheRunAndKeepsWhatAlreadyMoved() async throws {
        let runner = U5Runner()
        runner.uninstall = { [unowned runner] in try await runner.hangUntilCancelled() }
        let flow = makeFlow(runner)
        var finished = 0
        flow.onFinished = { finished += 1 }
        await flow.begin(u5Target())
        flow.confirmText = "DESINSTALAR"
        let running = Task { await flow.confirm() }
        while flow.phase != .applying { try await Task.sleep(for: .milliseconds(5)) }
        #expect(flow.canCancel)
        await flow.cancel()
        await running.value
        #expect(runner.cancelled && flow.phase == .result && flow.outcome?.cancelled == true)
        #expect(finished == 1 && !flow.lock.isBusy)
    }

    /// Cancelar a mitad: el núcleo devuelve el informe parcial; la hoja lo muestra y «Deshacer» devuelve lo movido.
    @Test func cancellingMidwayShowsThePartialReportAndUndoRestoresWhatMoved() async throws {
        let partial = try Contract.decoder.decode(
            SoftwareUninstall.self,
            from: Data(
                """
                {"mode":"applied","app":{"bundle_id":"com.acme.foo","name":"Foo","path":"/Applications/Foo.app","size_bytes":1000,"running":false},
                 "items":[
                  {"path":"/Applications/Foo.app","role":"app","confidence":null,"category":null,"size_bytes":1000,"status":"done","trash_path":"/Users/user/.Trash/Foo.app","detail":null},
                  {"path":"/Users/user/Library/Caches/a","role":"leftover","confidence":"exacta","category":"caches","size_bytes":10,"status":"done","trash_path":"/Users/user/.Trash/a","detail":null},
                  {"path":"/Users/user/Library/Caches/b","role":"leftover","confidence":"exacta","category":"caches","size_bytes":10,"status":"pending","trash_path":null,"detail":"cancelado antes de moverlo"}],
                 "freed_bytes":1010,"homebrew_cask":null,"cancelled":true}
                """.utf8))
        let restorer = U5Restorer()
        let flow = makeFlow(U5Runner(uninstall: { (partial, 143) }), restorer: restorer)
        await flow.begin(u5Target())
        flow.confirmText = "DESINSTALAR"
        await flow.confirm()
        let outcome = try #require(flow.outcome)
        #expect(flow.phase == .result && outcome.cancelled)
        #expect(outcome.moved.map(\.path) == ["/Applications/Foo.app", "/Users/user/Library/Caches/a"])
        #expect(outcome.skipped.map(\.path) == ["/Users/user/Library/Caches/b"] && outcome.freedBytes == 1010)
        #expect(flow.canUndo)
        await flow.undo()
        #expect(restorer.restored.map(\.from) == ["/Users/user/.Trash/Foo.app", "/Users/user/.Trash/a"])
        #expect(flow.hasUndone && !flow.canUndo)
    }

    @Test func aLongListKeepsEveryItemAndSummarises() async throws {
        let many = (0..<320).map { ("/Users/user/Library/Caches/com.acme.foo/\($0)", $0 % 7 == 0 ? "compartido" : "probable", $0 % 7 != 0, 100) }
        let report = try u5Leftovers2(items: many)
        let flow = makeFlow(U5Runner(leftovers: { report }))
        await flow.begin(u5Target())
        #expect(flow.leftovers?.leftovers.count == 320)
        #expect(flow.selection.count == 320 - 46 && flow.selectedBytes == (320 - 46) * 100)
        #expect(flow.groups.map(\.items.count) == [274, 46])
    }

    @Test func aHomebrewCaskIsShownAsInformationAndNeverRun() async throws {
        let report = try u5Leftovers2(cask: true, items: [])
        let runner = U5Runner(leftovers: { report })
        let flow = makeFlow(runner)
        await flow.begin(u5Target(source: "Homebrew"))
        #expect(flow.homebrewCask?.uninstallCommand == "brew uninstall --cask foo")
        #expect(flow.leftovers?.leftovers.isEmpty == true && flow.groups.isEmpty)
        #expect(runner.calls.count == 1)
    }

    @Test func dismissingWhileReadingDropsTheLateAnswer() async throws {
        let runner = U5Runner(leftovers: {
            try await Task.sleep(for: .milliseconds(150))
            return try u5Leftovers()
        })
        let flow = makeFlow(runner)
        let opening = Task { await flow.begin(u5Target()) }
        while flow.phase != .loading { try await Task.sleep(for: .milliseconds(5)) }
        await flow.cancelLoading()
        await opening.value
        #expect(flow.phase == .idle && flow.leftovers == nil && runner.cancelled)
    }
}

// MARK: Deshacer

@Suite @MainActor struct UninstallUndoTests {
    private func finished(_ restorer: U5Restorer, lock: DestructiveLock = DestructiveLock()) async throws -> UninstallFlow {
        let flow = makeFlow(U5Runner(), restorer: restorer)
        await flow.begin(u5Target())
        flow.confirmText = "DESINSTALAR"
        await flow.confirm()
        #expect(flow.phase == .result)
        return flow
    }

    @Test func undoMovesEveryItemBackWithTheTrashPathsTheCoreReturned() async throws {
        let restorer = U5Restorer()
        let flow = try await finished(restorer)
        var refreshed = 0
        flow.onFinished = { refreshed += 1 }
        #expect(flow.canUndo)
        await flow.undo()
        #expect(restorer.restored.count == 4)
        #expect(restorer.restored.contains { $0.from == "/Users/user/.Trash/Android Studio.app" && $0.to == "/Applications/Android Studio.app" })
        #expect(
            restorer.restored.contains {
                $0.from == "/Users/user/.Trash/AndroidStudio2025.1.2 2" && $0.to == "/Users/user/Library/Caches/Google/AndroidStudio2025.1.2"
            })
        #expect(flow.undone.count == 4 && flow.hasUndone && !flow.canUndo && flow.undoFailures.isEmpty)
        #expect(refreshed == 1 && !flow.lock.isBusy)
        await flow.undo()
        #expect(restorer.restored.count == 4)  // no se repite
    }

    @Test func aFailedRestoreIsReportedAndCanBeRetried() async throws {
        let restorer = U5Restorer()
        restorer.failing = ["/Applications/Android Studio.app"]
        let flow = try await finished(restorer)
        await flow.undo()
        #expect(flow.undone.count == 3 && !flow.hasUndone)
        #expect(flow.undoFailures["/Applications/Android Studio.app"] == RestoreError.destinationExists.text)
        #expect(flow.canUndo)
        restorer.failing = []
        await flow.undo()
        #expect(flow.undone.count == 4 && flow.hasUndone && flow.undoFailures.isEmpty)
    }

    @Test func aTrashPathOutsideTheTrashIsRefused() async throws {
        let sneaky = try u5UninstallReport(
            items: [("/Applications/Foo.app", "app", "done", "/etc/passwd", nil),
                    ("/Users/user/Library/Caches/x", "leftover", "done", "/Users/user/.Trash/../Documents/x", nil)],
            freed: 1)
        let restorer = U5Restorer()
        let flow = makeFlow(U5Runner(uninstall: { (sneaky, 0) }), restorer: restorer)
        await flow.begin(u5Target())
        flow.confirmText = "DESINSTALAR"
        await flow.confirm()
        await flow.undo()
        #expect(restorer.restored.isEmpty && flow.undoFailures.count == 2)
        #expect(flow.undoFailures.values.allSatisfy { $0 == RestoreError.notInTrash.text })
    }

    @Test func theRealRestorerMovesBackAndNeverOverwrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-u5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let trash = dir.appendingPathComponent("trash-item")
        let original = dir.appendingPathComponent("item")
        try "x".write(to: trash, atomically: true, encoding: .utf8)
        try FileManagerRestorer().restore(from: trash, to: original)
        #expect(FileManager.default.fileExists(atPath: original.path) && !FileManager.default.fileExists(atPath: trash.path))
        try "y".write(to: trash, atomically: true, encoding: .utf8)
        #expect(throws: RestoreError.destinationExists) { try FileManagerRestorer().restore(from: trash, to: original) }
        #expect(try String(contentsOf: original, encoding: .utf8) == "x")
        #expect(throws: RestoreError.missingInTrash) {
            try FileManagerRestorer().restore(from: dir.appendingPathComponent("nada"), to: dir.appendingPathComponent("otro"))
        }
    }
}

final class U5Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

// MARK: Contrato y puente

@Suite struct UninstallContractTests {
    @Test func theNewCommandsBuildTheDocumentedArguments() {
        #expect(Command.softwareLeftovers(app: "/Applications/Foo.app").arguments == ["--json", "software", "leftovers", "/Applications/Foo.app"])
        #expect(
            Command.softwareUninstall(app: "/Applications/Foo.app", items: []).arguments
                == ["--json", "software", "uninstall", "/Applications/Foo.app", "--apply", "--confirm", "DESINSTALAR", "--finder-auth"])
        #expect(Command.softwareUninstall(app: "a", items: ["b"]).isDestructive)
        #expect(!Command.softwareLeftovers(app: "a").isDestructive)
        #expect(Command.softwareLeftovers(app: "a").expectedKind == "software_leftovers")
        #expect(Command.softwareUninstall(app: "a", items: []).expectedKind == "software_uninstall")
    }

    @Test func theRealSamplesDecode() async throws {
        let runner = FixtureRunner(platform: "macos")
        let leftovers = try await runner.run(.softwareLeftovers(app: "x"), as: SoftwareLeftovers.self).data
        #expect(leftovers.app.bundleId == "com.google.android.studio" && !leftovers.app.running)
        #expect(leftovers.leftovers.first?.confidence == .exacta && leftovers.excluded.count == 2)
        let uninstall = try await runner.run(.softwareUninstall(app: "x", items: []), as: SoftwareUninstall.self).data
        #expect(uninstall.mode == .applied && uninstall.items.first?.role == .app && uninstall.items.first?.trashPath != nil)
    }

    @Test func exitCodeOneCarriesAReportOnlyForUninstall() throws {
        let body = try u5JSON("software-uninstall")
        let uninstall = Command.softwareUninstall(app: "a", items: [])
        let ok = try ResponseDecoder.decode(stdout: body, exitCode: 1, command: uninstall, as: SoftwareUninstall.self)
        #expect(ok.exitCode == 1)
        #expect(throws: BridgeError.self) {
            _ = try ResponseDecoder.decode(stdout: try u5JSON("software-leftovers"), exitCode: 1, command: .softwareLeftovers(app: "a"), as: SoftwareLeftovers.self)
        }
    }

    @Test func coreErrorsKeepTheirKind() throws {
        let body = Data(#"{"schema_version":1,"kind":"error","error":{"kind":"app_running","message":"Foo está abierta"}}"#.utf8)
        #expect(throws: BridgeError.cli(kind: "app_running", message: "Foo está abierta", exitCode: 10)) {
            _ = try ResponseDecoder.decode(stdout: body, exitCode: 10, command: .softwareUninstall(app: "a", items: []), as: SoftwareUninstall.self)
        }
        let presented = UninstallFlow.present(BridgeError.cli(kind: "app_running", message: "Foo está abierta", exitCode: 10), .softwareUninstall(app: "a", items: []))
        #expect(presented.hint?.contains("no cierra") == true)
    }
}

// MARK: Localizar el `.app` de cada fila

@Suite @MainActor struct AppCatalogTests {
    private func fakeApps(_ apps: [(folder: String, file: String, plist: [String: String])]) throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-u5-apps-\(UUID().uuidString)")
        for app in apps {
            let contents = root.appendingPathComponent(app.folder).appendingPathComponent(app.file + ".app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: app.plist, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
        }
        return root.path
    }

    @Test func matchesByFileNameThenByBundleNames() throws {
        let root = try fakeApps([
            (".", "Foo", ["CFBundleIdentifier": "com.acme.foo", "CFBundleShortVersionString": "2.1"]),
            (".", "Pages Creator Studio", ["CFBundleIdentifier": "com.apple.iWork.Pages", "CFBundleName": "Pages"]),
            (".", "Visual Studio Code", ["CFBundleIdentifier": "com.microsoft.VSCode", "CFBundleName": "Code"]),
            (".", "CuaDriver", ["CFBundleIdentifier": "com.trycua.driver", "CFBundleName": "Cua Driver"]),
            ("Utilities", "Terminal", ["CFBundleIdentifier": "com.apple.Terminal"]),
        ])
        defer { try? FileManager.default.removeItem(atPath: root) }
        let catalog = AppCatalog(roots: [root, root + "/no-existe"])
        #expect(catalog.count == 5)
        #expect(catalog.resolve(name: "Foo")?.version == "2.1")
        #expect(catalog.resolve(name: "Pages")?.path.hasSuffix("Pages Creator Studio.app") == true)
        #expect(catalog.resolve(name: "Code")?.bundleId == "com.microsoft.VSCode")
        #expect(catalog.resolve(name: "Cua Driver")?.path.hasSuffix("CuaDriver.app") == true)
        #expect(catalog.resolve(name: "\u{200E}foo")?.bundleId == "com.acme.foo")  // el carácter invisible de Mole
        #expect(catalog.resolve(name: "Terminal")?.protectionReason != nil)
        #expect(catalog.resolve(name: "Foo")?.protectionReason == nil)
        #expect(catalog.resolve(name: "Nada") == nil && catalog.resolve(name: "") == nil)
    }

    @Test func rowsKnowIfTheyCanBeUninstalled() async throws {
        let root = try fakeApps([
            (".", "Foo", ["CFBundleIdentifier": "com.acme.foo"]),
            (".", "Numbers", ["CFBundleIdentifier": "com.apple.iWork.Numbers"]),
        ])
        defer { try? FileManager.default.removeItem(atPath: root) }
        let json = """
            {"schema_version":1,"kind":"software","os":"macos","backend":"mole","data":{"mode":"preview","needs_privileges":false,
            "items":[\(["Foo", "Numbers", "Fantasma"].map { "{\"id\":\"app:\($0)\",\"name\":\"\($0)\",\"source\":\"App\",\"size_bytes\":5,\"last_used\":null,\"needs_privileges\":null,\"status\":\"pending\",\"detail\":null}" }.joined(separator: ","))],
            "total_bytes":null}}
            """
        let dir = try fixtureDirectory(replacing: "software.json") { _ in json }
        let model = MayordomoModel(runner: FixtureRunner(directory: dir), uninstall: makeFlow(U5Runner()))
        model.appRoots = [root]
        await model.refresh()
        let byName = Dictionary(uniqueKeysWithValues: model.visible.map { ($0.name, model.availability(of: $0)) })
        guard case .available(let ref) = byName["Foo"] else { Issue.record("Foo"); return }
        #expect(ref.path.hasSuffix("/Foo.app"))
        guard case .protected(let reason) = byName["Numbers"] else { Issue.record("Numbers"); return }
        #expect(reason.contains("Apple"))
        #expect(byName["Fantasma"] == .notFound)
    }

    @Test func startingAnUninstallOpensTheSheetAndRefreshesTheListAfterwards() async throws {
        let root = try fakeApps([(".", "Foo", ["CFBundleIdentifier": "com.acme.foo"])])
        defer { try? FileManager.default.removeItem(atPath: root) }
        let json = """
            {"schema_version":1,"kind":"software","os":"macos","backend":"mole","data":{"mode":"preview","needs_privileges":false,
            "items":[{"id":"app:Foo","name":"Foo","source":"App","size_bytes":5,"last_used":null,"needs_privileges":null,"status":"pending","detail":null}],
            "total_bytes":5}}
            """
        let dir = try fixtureDirectory(replacing: "software.json") { _ in json }
        let counting = U5CountingRunner(FixtureRunner(directory: dir))
        let flowRunner = U5Runner()
        let model = MayordomoModel(runner: counting, uninstall: makeFlow(flowRunner))
        model.appRoots = [root]
        await model.refresh()
        #expect(counting.softwareCalls == 1)
        await model.startUninstall(try #require(model.visible.first))
        #expect(model.uninstall.isOpen && model.uninstall.phase == .review)
        model.uninstall.confirmText = "DESINSTALAR"
        await model.uninstall.confirm()
        #expect(model.uninstall.phase == .result)
        #expect(counting.softwareCalls == 2)  // la lista (y su caché) se vuelven a leer
    }

    @Test func protectedAndMissingRowsNeverOpenTheSheet() async throws {
        let model = MayordomoModel(runner: FixtureRunner(platform: "macos"), uninstall: makeFlow(U5Runner()))
        model.appRoots = ["/no/existe"]
        await model.refresh()
        let item = try #require(model.visible.first)
        #expect(model.availability(of: item) == .notFound)
        await model.startUninstall(item)
        #expect(!model.uninstall.isOpen)
    }
}

final class U5CountingRunner: CrewdeckRunning, @unchecked Sendable {
    private let base: any CrewdeckRunning
    private let lock = NSLock()
    private var count = 0
    var softwareCalls: Int { lock.withLock { count } }

    init(_ base: any CrewdeckRunning) { self.base = base }

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        if command == .software { lock.withLock { count += 1 } }
        return try await base.run(command, as: type)
    }

    func cancel(_ command: Command) async { await base.cancel(command) }
}
