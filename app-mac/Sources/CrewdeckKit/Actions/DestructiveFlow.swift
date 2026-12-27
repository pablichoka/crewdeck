import Foundation
import Observation

/// Flujo de `clean` y `optimize` (3.7, 3.9, 3.10): vista previa (con «Cancelar») → hoja → `--apply`
/// (sin «Cancelar») → informe. Nada ejecuta `--apply` sin pasar por la hoja (`requestApply` → `confirmApply`).
@Observable @MainActor
public final class DestructiveFlow {
    public enum Helper: Sendable {
        case clean, optimize

        public func command(apply: Bool, admin: [String] = []) -> Command {
            switch self {
            case .clean: return .clean(apply: apply, admin: admin)
            case .optimize: return .optimize(apply: apply, admin: admin)
            }
        }

        /// Nombre en el candado y en los avisos.
        public var owner: String { self == .clean ? "Barrendero" : "Mecánico" }

        var cacheScreen: CacheScreen { self == .clean ? .barrendero : .mecanico }
    }

    public enum Phase: Equatable, Sendable { case idle, previewing, previewed, applying, reported }

    public let helper: Helper
    public let runner: any CrewdeckRunning
    public let lock: DestructiveLock
    /// Reloj inyectable (pruebas).
    public var now: @MainActor () -> Date = { Date() }
    /// Caché de disco de la vista previa (`nil` en pruebas que no la usan).
    @ObservationIgnored public var cache: ResultCache?
    /// La vista previa viene de la caché: sirve para mirar, no para `--apply` hasta revisar de nuevo.
    public private(set) var previewFromCache = false

    public private(set) var phase: Phase = .idle
    public private(set) var preview: ActionReport?
    public private(set) var previewAt: Date?
    /// Cuándo empezó la lectura o el `--apply` en curso (para el cronómetro del panel).
    public private(set) var since: Date?
    public private(set) var report: ActionReport?
    public private(set) var reportExit: Int32 = 0
    public private(set) var error: Presentacion?
    /// Aviso que no es un fallo: código 3, o candado ocupado.
    public private(set) var notice: Presentacion?
    public private(set) var failedWhileApplying = false
    /// La hoja de confirmación está abierta.
    public private(set) var isConfirming = false

    public init(helper: Helper, runner: any CrewdeckRunning, lock: DestructiveLock = .shared) {
        self.helper = helper
        self.runner = runner
        self.lock = lock
    }

    /// «Cancelar» solo existe en la vista previa, nunca durante `--apply` (I-06).
    public var canCancel: Bool { phase == .previewing }

    /// Lo que `--apply` hará según la vista previa (lo que lista la hoja).
    public var applyItems: [ActionItem] {
        guard let preview else { return [] }
        switch helper {
        case .clean: return preview.items.filter { $0.status == .pending && (!$0.needsPrivileges || AdminTask.isOffered($0)) }
        case .optimize: return preview.items.filter { OptimizeGrouping.kind(of: $0) == .willApply || AdminTask.isOffered($0) }
        }
    }

    public var canApply: Bool { phase == .previewed && !previewFromCache && !applyItems.isEmpty }

    public var summary: ConfirmSummary? {
        guard let preview else { return nil }
        switch helper {
        case .clean: return .clean(preview, previewAt: previewAt, now: now())
        case .optimize: return .optimize(preview, previewAt: previewAt, now: now())
        }
    }

    // MARK: Lectura

    private var autoloaded = false

    /// Una vez por sesión (al abrir la app o al entrar en la sección): pinta lo guardado y calcula la vista
    /// previa sin que nadie pulse nada. La tarea no cuelga de la vista: cambiar de sección no la corta.
    public func autoload() async {
        restoreCached()
        guard !autoloaded else { return }
        autoloaded = true
        guard phase == .idle || previewFromCache else { return }
        await Task { await self.loadPreview() }.value
    }

    /// Al abrir la pantalla: muestra la última vista previa guardada, sin lanzar nada. No sirve para aplicar.
    public func restoreCached() {
        guard phase == .idle, preview == nil,
            let cached = cache?.load(ActionReport.self, screen: helper.cacheScreen)
        else { return }
        preview = cached.value
        previewAt = cached.savedAt
        previewFromCache = true
        phase = .previewed
    }

    public func loadPreview() async {
        guard phase == .idle || phase == .previewed || phase == .reported else { return }
        let before = phase
        phase = .previewing
        since = now()
        error = nil
        notice = nil
        isConfirming = false
        let command = helper.command(apply: false)
        do {
            let outcome = try await runner.run(command, as: ActionReport.self)
            preview = outcome.data
            previewAt = now()
            previewFromCache = false
            cache?.store(outcome.data, screen: helper.cacheScreen)
            report = nil
            reportExit = 0
            phase = .previewed
        } catch {
            self.error = present(error, command)
            failedWhileApplying = false
            phase = before == .reported ? .reported : (preview != nil ? .previewed : .idle)
        }
    }

    /// Mata la lectura en curso. El `run` en vuelo termina con `BridgeError.cancelled`.
    public func cancelPreview() async {
        guard canCancel else { return }
        await runner.cancel(helper.command(apply: false))
    }

    // MARK: Acción destructiva

    public func requestApply() {
        guard canApply else { return }
        notice = nil
        isConfirming = true
    }

    public func dismissSheet() { isConfirming = false }

    /// Único camino a `--apply`: exige hoja abierta y candado libre.
    public func confirmApply() async {
        guard phase == .previewed, isConfirming else { return }
        isConfirming = false
        guard lock.acquire(helper.owner) else {
            notice = Presentacion(style: .banner, severity: .info, message: lock.busyMessage())
            return
        }
        defer { lock.release(helper.owner) }
        phase = .applying
        since = now()
        error = nil
        notice = nil
        let command = helper.command(apply: true, admin: applyItems.filter(AdminTask.isOffered).map(\.id))
        do {
            let outcome = try await runner.run(command, as: ActionReport.self)
            report = outcome.data
            reportExit = outcome.exitCode
            notice = ErrorPresentation.notice(forReportExitCode: outcome.exitCode)
            // Lo que se guardó como vista previa ya no es verdad: Mole acaba de aplicarlo.
            cache?.remove(screen: helper.cacheScreen)
            preview = nil
            previewAt = nil
            phase = .reported
        } catch {
            self.error = present(error, command)
            failedWhileApplying = true
            phase = .previewed
        }
    }

    /// «Reintentar»: una lectura fallida se repite; un `--apply` fallido vuelve a pedir la hoja.
    public func retry() async {
        if failedWhileApplying { requestApply() } else { await loadPreview() }
    }

    private func present(_ error: Error, _ command: Command) -> Presentacion {
        if let bridge = error as? BridgeError { return ErrorPresentation.make(bridge, for: command) }
        return ErrorPresentation.make(.launchFailed("\(error)"), for: command)
    }
}
