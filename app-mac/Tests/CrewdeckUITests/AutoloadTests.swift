import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

/// Lee las muestras, apunta cada orden y tarda un poco, para poder cancelar a quien espera.
private final class SlowRunner: CrewdeckRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [Command] = []
    var calls: [Command] { lock.withLock { seen } }

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        lock.withLock { seen.append(command) }
        try await Task.sleep(for: .milliseconds(50))
        return try await FixtureRunner().run(command, as: type)
    }

    func cancel(_ command: Command) async {}
}

@MainActor @Suite struct AutoloadTests {
    @Test func leavingTheSectionDoesNotCancelOrRestartTheLoad() async throws {
        let runner = SlowRunner()
        let model = MayordomoModel(runner: runner)
        let view = Task { await model.autoload() }  // la `.task` de la pantalla
        try await Task.sleep(for: .milliseconds(10))
        view.cancel()  // se cambia de sección
        await model.autoload()  // y se vuelve
        await view.value
        #expect(model.report != nil && model.error == nil)
        #expect(runner.calls == [.software])
    }

    @Test func aPreviewIsComputedOnceWithoutPressingAnything() async {
        let runner = SlowRunner()
        let flow = DestructiveFlow(helper: .optimize, runner: runner, lock: DestructiveLock())
        await flow.autoload()
        await flow.autoload()
        #expect(flow.phase == .previewed && flow.canApply)
        #expect(runner.calls == [.optimize(apply: false)])
    }
}
