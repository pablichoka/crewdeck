import CrewdeckKit
import Observation

/// Modelo de `BarrenderoScreen` (`clean`, 3.7). El flujo (vista previa, hoja, `--apply`, informe) es el de
/// `DestructiveFlow`; sin selección de categorías (D-C3).
@Observable @MainActor
public final class BarrenderoModel {
    public let runner: any CrewdeckRunning
    public let flow: DestructiveFlow

    public init(runner: any CrewdeckRunning, lock: DestructiveLock = .shared) {
        self.runner = runner
        flow = DestructiveFlow(helper: .clean, runner: runner, lock: lock)
    }

    /// Repite la lectura de la pantalla (⌘R): la vista previa. Nunca lanza `--apply`.
    public func refresh() async { await flow.loadPreview() }

    /// Lo que `clean` liberaría: `total_bytes` o, si falta, la suma de los elementos.
    public var previewTotal: Int? {
        guard let preview = flow.preview else { return nil }
        return preview.totalBytes ?? preview.items.compactMap(\.bytes).reduce(0, +)
    }
}
