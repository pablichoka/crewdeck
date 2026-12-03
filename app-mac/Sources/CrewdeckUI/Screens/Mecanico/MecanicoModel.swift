import CrewdeckKit
import Observation

/// Modelo de `MecanicoScreen` (`optimize`, 3.7): mismo flujo que el Barrendero, con la vista previa
/// agrupada por `detail` y sin elegir tareas (D-C3).
@Observable @MainActor
public final class MecanicoModel {
    public let runner: any CrewdeckRunning
    public let flow: DestructiveFlow

    public init(runner: any CrewdeckRunning, lock: DestructiveLock = .shared) {
        self.runner = runner
        flow = DestructiveFlow(helper: .optimize, runner: runner, lock: lock)
    }

    /// Repite la lectura de la pantalla (⌘R): la vista previa. Nunca lanza `--apply`.
    public func refresh() async { await flow.loadPreview() }

    /// Vista previa agrupada por resultado previsto («Se aplicará», «Requiere atención»…).
    public var groups: [OptimizeGroup] { OptimizeGrouping.groups(flow.preview?.items ?? []) }
}
