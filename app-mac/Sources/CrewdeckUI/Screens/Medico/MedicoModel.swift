import CrewdeckKit
import Foundation
import Observation

/// Modelo del Médico (3.7): lee `status` cada 10 s mientras la pantalla está visible y la app activa,
/// guarda las últimas 60 muestras en memoria y deja el último informe para pintar.
@Observable @MainActor
public final class MedicoModel {
    public static let historyLimit = 60
    public static let interval: Duration = .seconds(10)

    /// Una muestra de la gráfica: CPU y memoria usada, en porcentaje.
    public struct Sample: Equatable, Sendable {
        public let cpu: Double
        public let memory: Double
    }

    public let runner: any CrewdeckRunning
    /// «Limpiar» lo purgable.
    public let snapshots: SnapshotsFlow
    /// Caché de disco: pinta al instante el último informe al abrir (después se relee; es barato).
    @ObservationIgnored public var cache: ResultCache?
    public private(set) var status: Status?
    public private(set) var history: [Sample] = []
    public private(set) var error: Presentacion?
    public private(set) var isLoading = false
    public private(set) var isPaused = false
    public private(set) var isVisible = false
    public private(set) var isAppActive = true

    private let sleep: @Sendable (Duration) async throws -> Void

    /// `sleep` es el reloj: en las pruebas se inyecta uno que no espera.
    public init(
        runner: any CrewdeckRunning,
        sleep: @escaping @Sendable (Duration) async throws -> Void = MedicoModel.systemSleep
    ) {
        self.runner = runner
        self.snapshots = SnapshotsFlow(runner: runner)
        self.sleep = sleep
    }

    /// El reloj real del temporizador. Una función suelta (no un cierre dentro del valor por defecto del `init`):
    /// con el cierre embebido el compilador generaba un `swift_task_dealloc` fuera de orden al cancelarse `run()`.
    public static let systemSleep: @Sendable (Duration) async throws -> Void = { duration in
        let nanos = duration.components.seconds * 1_000_000_000 + duration.components.attoseconds / 1_000_000_000
        try await Task.sleep(nanoseconds: UInt64(max(nanos, 0)))
    }

    /// Solo se refresca solo con la pantalla visible, la app activa y sin pausa manual.
    public var isAutoRefreshing: Bool { isVisible && isAppActive && !isPaused }

    public func setVisible(_ visible: Bool) { isVisible = visible }
    public func setAppActive(_ active: Bool) { isAppActive = active }

    /// Pausar o reanudar; al reanudar lee de inmediato.
    public func togglePause() async {
        isPaused.toggle()
        if !isPaused { await refresh() }
    }

    /// Al abrir la pantalla: el último informe guardado, sin lanzar nada. No entra en la gráfica.
    public func restoreCached() {
        guard status == nil, let cached = cache?.load(Status.self, screen: .medico) else { return }
        status = cached.value
    }

    /// Una lectura (⌘R). No se solapa con otra en curso. Ante un error conserva el último informe.
    public func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let command = Command.status
        do {
            let report = try await runner.run(command, as: Status.self).data
            status = report
            error = nil
            cache?.store(report, screen: .medico)
            append(report)
        } catch let bridge as BridgeError {
            error = ErrorPresentation.make(bridge, for: command)
        } catch {
            self.error = ErrorPresentation.make(.launchFailed("\(error)"), for: command)
        }
    }

    /// Un paso del temporizador: lee solo si procede.
    public func tick() async {
        if isAutoRefreshing { await refresh() }
    }

    /// Bucle del temporizador; acaba al cancelar la tarea (la pantalla se va) o si el reloj falla.
    public func run() async {
        while !Task.isCancelled {
            do { try await sleep(Self.interval) } catch { return }
            await tick()
        }
    }

    private func append(_ report: Status) {
        let memory =
            report.memory.totalBytes > 0
            ? Double(report.memory.usedBytes) / Double(report.memory.totalBytes) * 100 : 0
        history.append(Sample(cpu: report.cpu.usagePercent, memory: memory))
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
    }
}
