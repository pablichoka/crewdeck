import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

/// Runner que cuenta las lecturas y puede fallar a demanda; delega en `FixtureRunner`.
final class ScriptedRunner: CrewdeckRunning, @unchecked Sendable {
    private let lock = NSLock()
    private let inner: FixtureRunner
    private var calls: [Command] = []
    private var failure: BridgeError?

    init(platform: String = "macos", overrides: [Command: String] = [:]) {
        inner = FixtureRunner(platform: platform, overrides: overrides)
    }

    var count: Int { lock.withLock { calls.count } }
    func failNext(_ error: BridgeError?) { lock.withLock { failure = error } }

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        let error: BridgeError? = lock.withLock {
            calls.append(command)
            return failure
        }
        if let error { throw error }
        return try await inner.run(command, as: type)
    }

    func cancel(_ command: Command) async {}
}

@Suite @MainActor struct MedicoTests {
    @Test func loadsTheMacosAndLinuxSamples() async {
        for platform in ["macos", "linux", "linux-arch"] {
            let model = MedicoModel(runner: FixtureRunner(platform: platform))
            await model.refresh()
            #expect(model.error == nil, "\(platform)")
            #expect(model.status?.healthScore != nil)
            #expect(model.history.count == 1)
            #expect(model.history[0].memory > 0 && model.history[0].memory <= 100)
        }
        // Lo que solo da un SO llega como nulo y no rompe nada.
        let linux = MedicoModel(runner: FixtureRunner(platform: "linux"))
        await linux.refresh()
        #expect(linux.status?.batteries == nil && linux.status?.bluetooth == nil)
        let mac = MedicoModel(runner: FixtureRunner(platform: "macos"))
        await mac.refresh()
        #expect(mac.status?.bluetooth?.isEmpty == false && mac.status?.peripherals == nil)
    }

    @Test func nullFieldsAreNotPainted() async {
        let model = MedicoModel(runner: FixtureRunner(platform: "macos"))
        await model.refresh()
        let names = model.status?.equipmentRows.map(\.name) ?? []
        // `hardware.model`, `cpu_model`, `refresh_rate`, `temperature_c` y `restart_reason` son null en la muestra.
        for hidden in ["Modelo", "Procesador", "Pantalla", "Temperatura", "Último reinicio"] {
            #expect(!names.contains(hidden), "\(hidden)")
        }
        #expect(names.contains("Nombre") && names.contains("Encendido"))
        #expect(model.status?.equipmentRows.allSatisfy { !$0.value.isEmpty } == true)
    }

    @Test func historyIsBoundedTo60() async {
        let model = MedicoModel(runner: FixtureRunner(platform: "macos"))
        for _ in 0..<(MedicoModel.historyLimit + 15) { await model.refresh() }
        #expect(model.history.count == 60)
        #expect(MedicoModel.historyLimit == 60)
    }

    @Test func pausesWithoutAVisibleScreen() async {
        let runner = ScriptedRunner()
        let model = MedicoModel(runner: runner)
        // Sin pantalla visible no lee.
        await model.tick()
        #expect(runner.count == 0)
        model.setVisible(true)
        await model.tick()
        #expect(runner.count == 1)
        // App en segundo plano: no lee.
        model.setAppActive(false)
        await model.tick()
        #expect(runner.count == 1)
        model.setAppActive(true)
        // Pausa manual: no lee, y al reanudar lee de inmediato.
        await model.togglePause()
        #expect(model.isPaused)
        await model.tick()
        #expect(runner.count == 1)
        await model.togglePause()
        #expect(!model.isPaused && runner.count == 2)
        // La pantalla se oculta.
        model.setVisible(false)
        await model.tick()
        #expect(runner.count == 2)
    }

    @Test func timerUsesTheInjectedClockEvery10Seconds() async {
        let runner = ScriptedRunner()
        let waits = Waits()
        let model = MedicoModel(runner: runner) { duration in
            try await waits.next(duration)
        }
        model.setVisible(true)
        await model.run()
        // El reloj falso deja pasar 3 esperas y a la cuarta cancela: 3 lecturas, todas de 10 s.
        #expect(runner.count == 3)
        #expect(await waits.recorded == Array(repeating: .seconds(10), count: 4))
    }

    @Test func errorKeepsTheLastReport() async {
        let runner = ScriptedRunner()
        let model = MedicoModel(runner: runner)
        await model.refresh()
        runner.failNext(.watchdogTimeout(seconds: 90))
        await model.refresh()
        #expect(model.status != nil)
        #expect(model.error?.message == "Crewdeck no respondió en 90 s.")
        #expect(model.history.count == 1)
        runner.failNext(nil)
        await model.refresh()
        #expect(model.error == nil && model.history.count == 2)
    }

    @Test func missingMoleIsAFullScreenError() async {
        let model = MedicoModel(
            runner: FixtureRunner(platform: "macos", overrides: [.status: "error-backend-unavailable"]))
        await model.refresh()
        #expect(model.status == nil)
        #expect(model.error?.style == .fullScreen && model.error?.linksToDiagnostico == true)
    }

    @Test func formatting() {
        #expect(MedicoFormat.decimal(9.179) == "9,2")
        #expect(MedicoFormat.percent(51.375) == "51,4 %")
        #expect(MedicoFormat.uptime(853_677) == "9 d 21 h")
        #expect(MedicoFormat.uptime(3600 * 2 + 120) == "2 h 2 min")
        #expect(MedicoFormat.pressure("normal").label == "Normal")
        #expect(MedicoFormat.pressure("warn").color == Theme.warning)
        #expect(MedicoFormat.pressure("raro").color == Theme.danger)
    }
}

/// Reloj falso: no espera, apunta cada petición y cancela a la cuarta.
actor Waits {
    private(set) var recorded: [Duration] = []

    func next(_ duration: Duration) throws {
        recorded.append(duration)
        if recorded.count > 3 { throw CancellationError() }
    }
}
