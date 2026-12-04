import CrewdeckKit
import Foundation
import Observation

/// Modelo de `HomeScreen` (3.6). Lo único que lee es `core status --json --offline` (rápido, sin red) para
/// el estado de Mole; el resto del inicio son las cinco tarjetas.
@Observable @MainActor
public final class HomeModel {
    public let runner: any CrewdeckRunning
    /// Guía de primer arranque: sale sola la primera vez y se reabre desde aquí o desde Diagnóstico.
    public let onboarding: OnboardingModel

    public private(set) var core: CoreStatus?
    public private(set) var coreError: Presentacion?
    public private(set) var isLoading = false
    public var showOnboarding = false
    /// Caché de disco: se pinta al instante el último estado de Mole y se relee al abrir (es barato).
    @ObservationIgnored public var cache: ResultCache?

    /// Abre la pantalla de un ayudante. Lo conecta quien tiene la navegación (`AppShell`); sin conectar,
    /// las tarjetas no hacen nada y se navega con la barra lateral.
    public var onNavigate: (@MainActor (Route) -> Void)?

    public init(runner: any CrewdeckRunning) {
        self.runner = runner
        onboarding = OnboardingModel(runner: runner)
    }

    public init(runner: any CrewdeckRunning, onboarding: OnboardingModel) {
        self.runner = runner
        self.onboarding = onboarding
    }

    /// Al aparecer la pantalla: comprueba el acceso al disco en cada arranque (1.4.7), lee Mole y abre la
    /// guía si es la primera vez.
    public func start() async {
        onboarding.checkAccess()
        // La sonda del ayudante corre `doctor` (unos 2 s): no retrasa el resto.
        Task { [onboarding] in await onboarding.checkHelperAccess() }
        if core == nil, let cached = cache?.load(CoreStatus.self, screen: .home) { core = cached.value }
        await refresh()
        if onboarding.isFirstRun { showOnboarding = true }
    }

    /// Repite la lectura de la pantalla (⌘R).
    public func refresh() async {
        isLoading = true
        defer { isLoading = false }
        let command = Command.coreStatus(offline: true)
        do {
            core = try await runner.run(command, as: CoreStatus.self).data
            coreError = nil
            if let core { cache?.store(core, screen: .home) }
        } catch let error as BridgeError {
            core = nil
            coreError = ErrorPresentation.make(error, for: command)
        } catch {
            core = nil
            coreError = ErrorPresentation.make(.launchFailed("\(error)"), for: command)
        }
    }

    public func open(_ route: Route) {
        onNavigate?(route)
    }

    /// Línea de estado de Mole bajo las tarjetas.
    public var moleLine: String? {
        guard let core else { return nil }
        if let installed = core.installed { return "Mole \(installed.moleVersion) instalado" }
        return "Mole sin instalar: \(ErrorPresentation.missingMoleCommand)"
    }

    public var moleReady: Bool { core?.installed != nil }
}
