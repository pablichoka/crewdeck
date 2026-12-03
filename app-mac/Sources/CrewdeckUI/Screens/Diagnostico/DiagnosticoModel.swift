import CrewdeckKit
import Observation

/// Modelo de `DiagnosticoScreen`. R10 solo fija el nombre y el inicializador; la tarjeta que rellena la pantalla
/// añade aquí el estado y las acciones.
@Observable @MainActor
public final class DiagnosticoModel {
    public let runner: any CrewdeckRunning

    public init(runner: any CrewdeckRunning) {
        self.runner = runner
    }

    /// Repite la lectura de la pantalla (⌘R).
    public func refresh() async {}
}
