import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

/// El `crewdeck` falso `destructive.sh` (nada del Mac). Se lanza con `StubRunner`, no con `CLIBridge`: este usa
/// `waitUntilExit`, que con salidas instantáneas de stubs a veces no vuelve (hallazgo, ver la entrega).
enum StubBridge {
    /// `applyExit`: 0 informe `applied`, 3 todo `needs_privileges`, 1 `backend_failed`.
    static func make(applyExit: Int, argsFile: URL? = nil) -> StubRunner {
        var env = ["STUB_APPLY_EXIT": "\(applyExit)"]
        if let argsFile { env["STUB_ARGSFILE"] = argsFile.path }
        return StubRunner.stub("destructive", environment: env)
    }

    static func argsFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-c5-args-\(UUID().uuidString)")
    }

    /// Una línea por llamada al stub (`--json clean`, `--json clean --apply`…).
    static func calls(_ file: URL) -> [String] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
}

/// Runner que se queda esperando en la orden que se le indique, para ver el estado «en curso» y cancelar.
final class GatedRunner: CrewdeckRunning, @unchecked Sendable {
    private let inner: FixtureRunner
    private let hold: (Command) -> Bool
    private let lock = NSLock()
    private var gates: [Command: CheckedContinuation<Void, any Error>] = [:]
    private var ran: [Command] = []
    private var cancelled: [Command] = []

    init(hold: @escaping (Command) -> Bool, overrides: [Command: String] = [:]) {
        self.hold = hold
        inner = FixtureRunner(platform: "macos", overrides: overrides)
    }

    var commands: [Command] { lock.withLock { ran } }
    var cancels: [Command] { lock.withLock { cancelled } }
    func isHolding(_ command: Command) -> Bool { lock.withLock { gates[command] != nil } }

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        lock.withLock { ran.append(command) }
        if hold(command) {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                lock.withLock { gates[command] = c }
            }
        }
        return try await inner.run(command, as: type)
    }

    func cancel(_ command: Command) async {
        let gate = lock.withLock { cancelled.append(command); return gates.removeValue(forKey: command) }
        gate?.resume(throwing: BridgeError.cancelled)
    }

    func release(_ command: Command) {
        lock.withLock { gates.removeValue(forKey: command) }?.resume()
    }
}

/// Espera (hasta 5 s) a que se cumpla una condición del modelo.
@MainActor func waitUntil(_ condition: @MainActor () -> Bool) async {
    for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}

@Suite @MainActor struct BarrenderoTests {
    private func model(applyExit: Int, args: URL? = nil, lock: DestructiveLock = DestructiveLock()) -> BarrenderoModel {
        BarrenderoModel(runner: StubBridge.make(applyExit: applyExit, argsFile: args), lock: lock)
    }

    @Test func previewThenSheetThenApplyWithStub0GivesTheAppliedReport() async throws {
        let args = StubBridge.argsFile()
        defer { try? FileManager.default.removeItem(at: args) }
        let lock = DestructiveLock()
        let model = model(applyExit: 0, args: args, lock: lock)
        #expect(model.flow.phase == .idle)

        await model.refresh()
        #expect(model.flow.phase == .previewed)
        #expect(model.flow.canApply)
        #expect(model.previewTotal == 36_393_411_584)
        #expect(StubBridge.calls(args) == ["--json clean"])  // la vista previa no aplica nada

        await model.flow.confirmApply()  // sin hoja abierta no hace nada
        #expect(StubBridge.calls(args) == ["--json clean"])
        #expect(model.flow.phase == .previewed)

        model.flow.requestApply()
        #expect(model.flow.isConfirming)
        #expect(model.flow.summary?.title == "¿Limpiar 36,4 GB?")
        #expect(StubBridge.calls(args) == ["--json clean"])  // abrir la hoja tampoco

        await model.flow.confirmApply()
        #expect(StubBridge.calls(args) == ["--json clean", "--json clean --apply"])
        #expect(model.flow.phase == .reported)
        #expect(model.flow.reportExit == 0)
        let report = try #require(model.flow.report)
        #expect(report.mode == .applied)
        #expect(report.items.map(\.status) == [.skipped, .done, .done, .failed])
        #expect(model.flow.notice == nil && model.flow.error == nil)
        #expect(!model.flow.isConfirming)
        #expect(!lock.isBusy)
    }

    @Test func stub3ReportsEverythingNeedsPrivilegesWithTheNotice() async throws {
        let model = model(applyExit: 3)
        await model.refresh()
        model.flow.requestApply()
        await model.flow.confirmApply()
        #expect(model.flow.phase == .reported)
        #expect(model.flow.reportExit == 3)
        let report = try #require(model.flow.report)
        #expect(report.items.allSatisfy { $0.status == .skipped && $0.detail == detailNeedsPrivileges && $0.needsPrivileges })
        #expect(model.flow.notice?.severity == .warning)
        #expect(model.flow.notice?.message == ErrorPresentation.noPrivilegesNotice)
    }

    @Test func stub1ShowsBackendFailedAndRetryReopensTheSheet() async {
        let lock = DestructiveLock()
        let model = model(applyExit: 1, lock: lock)
        await model.refresh()
        model.flow.requestApply()
        await model.flow.confirmApply()
        #expect(model.flow.phase == .previewed)  // la vista previa sigue, no hay informe
        #expect(model.flow.report == nil)
        #expect(model.flow.error?.severity == .danger)
        #expect(model.flow.error?.canRetry == true)
        #expect(model.flow.error?.message.contains("salió con código 9") == true)
        #expect(!lock.isBusy)
        await model.flow.retry()  // reintentar un --apply vuelve a pedir la hoja, no lo repite solo
        #expect(model.flow.isConfirming)
        #expect(model.flow.phase == .previewed)
    }

    @Test func cancelInPreviewCallsCancelAndGoesBackToIdle() async {
        let runner = GatedRunner(hold: { !$0.isDestructive })
        let model = BarrenderoModel(runner: runner, lock: DestructiveLock())
        let reading = Task { await model.refresh() }
        await waitUntil { model.flow.phase == .previewing && runner.isHolding(.clean(apply: false)) }
        #expect(model.flow.canCancel)
        await model.flow.cancelPreview()
        await reading.value
        #expect(runner.cancels == [.clean(apply: false)])
        #expect(model.flow.phase == .idle)
        #expect(model.flow.error?.message == "Operación cancelada.")
        #expect(model.flow.preview == nil)
    }

    @Test func thereIsNoCancelDuringApplyAndCancelDoesNothing() async {
        let runner = GatedRunner(hold: { $0.isDestructive }, overrides: [.clean(apply: true): "manual-clean-applied-privileges"])
        let model = BarrenderoModel(runner: runner, lock: DestructiveLock())
        await model.refresh()
        model.flow.requestApply()
        let applying = Task { await model.flow.confirmApply() }
        await waitUntil { model.flow.phase == .applying && runner.isHolding(.clean(apply: true)) }
        #expect(!model.flow.canCancel)
        await model.flow.cancelPreview()
        #expect(runner.cancels.isEmpty)
        #expect(model.flow.phase == .applying)
        runner.release(.clean(apply: true))
        await applying.value
        #expect(model.flow.phase == .reported)
    }

    @Test func aSecondDestructiveIsRejectedWhileApplyRuns() async {
        let lock = DestructiveLock()
        let barrendero = GatedRunner(hold: { $0.isDestructive }, overrides: [.clean(apply: true): "manual-clean-applied-privileges"])
        let mecanicoRunner = GatedRunner(hold: { _ in false })
        let cleaner = BarrenderoModel(runner: barrendero, lock: lock)
        let mechanic = MecanicoModel(runner: mecanicoRunner, lock: lock)
        await cleaner.refresh()
        await mechanic.refresh()
        cleaner.flow.requestApply()
        let applying = Task { await cleaner.flow.confirmApply() }
        await waitUntil { lock.holder == "Barrendero" }

        mechanic.flow.requestApply()
        await mechanic.flow.confirmApply()
        #expect(mechanic.flow.phase == .previewed)  // no se ejecutó
        #expect(!mecanicoRunner.commands.contains(.optimize(apply: true)))
        #expect(mechanic.flow.notice?.message.contains("Barrendero") == true)
        #expect(lock.holder == "Barrendero")

        barrendero.release(.clean(apply: true))
        await applying.value
        #expect(!lock.isBusy)
        mechanic.flow.requestApply()  // ya libre: ahora sí pasa por la hoja
        #expect(mechanic.flow.isConfirming)
    }

    @Test func nothingToCleanWithoutPrivilegesDisablesApply() async throws {
        let dir = try fixtureDirectory(replacing: "clean.json") { text in
            text.replacingOccurrences(of: "\"status\":\"pending\"", with: "\"status\":\"skipped\"")
        }
        let model = BarrenderoModel(runner: FixtureRunner(directory: dir), lock: DestructiveLock())
        await model.refresh()
        #expect(!model.flow.canApply)
        model.flow.requestApply()
        #expect(!model.flow.isConfirming)
    }

    @Test func missingMoleIsAFullScreenErrorWithTheCommand() async {
        let runner = FixtureRunner(platform: "macos", overrides: [.clean(apply: false): "error-backend-unavailable"])
        let model = BarrenderoModel(runner: runner, lock: DestructiveLock())
        await model.refresh()
        #expect(model.flow.phase == .idle)
        #expect(model.flow.error?.style == .fullScreen)
        #expect(model.flow.error?.hint == ErrorPresentation.missingMoleCommand)
    }
}
