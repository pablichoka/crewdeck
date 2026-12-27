import Foundation
import Observation

/// Mueve de vuelta lo que el núcleo mandó a la Papelera. La real es `FileManager.moveItem` (un `rename`
/// dentro del mismo volumen); las pruebas usan una falsa y nunca tocan la Papelera real.
public protocol Restoring: Sendable {
    func restore(from trash: URL, to original: URL) throws
}

public struct FileManagerRestorer: Restoring {
    public init() {}

    public func restore(from trash: URL, to original: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: trash.path) else { throw RestoreError.missingInTrash }
        guard !fm.fileExists(atPath: original.path) else { throw RestoreError.destinationExists }
        do {
            try fm.moveItem(at: trash, to: original)
        } catch CocoaError.fileWriteNoPermission {
            throw RestoreError.needsFinder
        }
    }
}

public enum RestoreError: Error, Equatable, Sendable {
    case missingInTrash
    case destinationExists
    case notInTrash
    case unexpectedDestination
    case needsFinder

    public var text: String {
        switch self {
        case .missingInTrash: return "Ya no está en la Papelera (¿la vaciaste o la sacaste a mano?)."
        case .destinationExists: return "Ya hay algo en su sitio original: no se pisa."
        case .notInTrash: return "La ruta que devolvió Crewdeck no está en tu Papelera."
        case .unexpectedDestination: return "El destino no es el que se movió."
        case .needsFinder: return "Pide administrador: en la Papelera de Finder, clic derecho → «Volver a poner»."
        }
    }
}

/// La app de una fila, ya localizada, que se quiere desinstalar.
public struct UninstallTarget: Equatable, Sendable {
    public let name: String
    public let source: String
    public let app: AppRef

    public init(name: String, source: String, app: AppRef) {
        self.name = name
        self.source = source
        self.app = app
    }
}

/// Resultado de desinstalar, agrupado para la hoja final.
public struct UninstallOutcome: Equatable, Sendable {
    public let moved: [UninstallItem]
    public let failed: [UninstallItem]
    public let skipped: [UninstallItem]
    public let freedBytes: Int
    /// Cancelada a mitad: `moved` es lo que ya estaba en la Papelera y `skipped` lo que quedó pendiente.
    /// Sin informe (el núcleo murió sin escribirlo) llega vacío aunque algo se haya movido.
    public let cancelled: Bool

    public var isComplete: Bool { !cancelled && failed.isEmpty }
}

/// Desinstalar una app desde el Mayordomo: restos (solo lectura) → hoja con casillas → `software uninstall`
/// → resultado y «Deshacer». Nada ejecuta `uninstall` sin pasar por `confirm()`, que exige la hoja en
/// revisión, el texto `DESINSTALAR`, la app cerrada, el permiso de disco y el candado global (I-06).
@Observable @MainActor
public final class UninstallFlow {
    public enum Phase: Equatable, Sendable { case idle, loading, review, applying, result }

    public static let owner = "Mayordomo"
    public static let runningBlocker = "La app está abierta: ciérrala tú y vuelve a comprobar."

    public let runner: any CrewdeckRunning
    public let lock: DestructiveLock
    public var restorer: any Restoring
    public var home: String
    /// Se llama al terminar (movido o deshecho) para que el Mayordomo vuelva a leer su lista y su caché.
    @ObservationIgnored public var onFinished: (@MainActor () async -> Void)?

    /// Sonda del Acceso total al disco de la app (las pruebas y capturas ponen una falsa).
    public var detector: any DiskAccessDetecting
    private let memory: DiskAccessMemory
    /// Sonda del ayudante `crewdeck` (viene del primer arranque; `nil` si aún no se ha mirado).
    @ObservationIgnored public var helperAccess: @MainActor () -> DiskAccess? = { nil }
    private var current: Command?

    public private(set) var phase: Phase = .idle
    public private(set) var target: UninstallTarget?
    public private(set) var leftovers: SoftwareLeftovers?
    public private(set) var selection: Set<String> = []
    public var confirmText = ""
    public private(set) var error: Presentacion?
    public private(set) var notice: Presentacion?
    public private(set) var diskAdvice: DiskAccessAdvice = .none
    public private(set) var since: Date?
    public private(set) var outcome: UninstallOutcome?
    public private(set) var undone: Set<String> = []
    public private(set) var undoFailures: [String: String] = [:]
    public private(set) var isUndoing = false
    public private(set) var hasUndone = false

    public init(
        runner: any CrewdeckRunning, lock: DestructiveLock = .shared, restorer: any Restoring = FileManagerRestorer(),
        home: String = NSHomeDirectory(), detector: any DiskAccessDetecting = FolderDiskAccessDetector(),
        memory: DiskAccessMemory = DiskAccessMemory()
    ) {
        self.runner = runner
        self.lock = lock
        self.restorer = restorer
        self.home = home
        self.detector = detector
        self.memory = memory
    }

    // MARK: Estado derivado

    public var isOpen: Bool { phase != .idle }
    public var needsDiskAccess: Bool { diskAdvice != .none }
    public var appIsRunning: Bool { leftovers?.app.running ?? false }
    public var homebrewCask: HomebrewCask? { outcomeCask ?? leftovers?.homebrewCask }
    private var outcomeCask: HomebrewCask?

    /// Restos agrupados por confianza, en el orden de la hoja; los grupos vacíos no salen.
    public var groups: [(confidence: LeftoverConfidence, items: [Leftover])] {
        let all = leftovers?.leftovers ?? []
        return LeftoverConfidence.allCases.compactMap { level in
            let items = all.filter { $0.confidence == level }
            return items.isEmpty ? nil : (level, items)
        }
    }

    public var selectedLeftovers: [Leftover] { (leftovers?.leftovers ?? []).filter { selection.contains($0.path) } }
    public var selectedBytes: Int { selectedLeftovers.reduce(0) { $0 + ($1.sizeBytes ?? 0) } }
    public var appBytes: Int { leftovers?.app.sizeBytes ?? 0 }
    public var totalBytes: Int { appBytes + selectedBytes }
    public var selectedSharedCount: Int { selectedLeftovers.filter { $0.confidence == .compartido }.count }

    public var phraseMatches: Bool { confirmText == Command.uninstallPhrase }

    /// Todo lo que impide pulsar «Desinstalar»; vacío si se puede.
    public var blockers: [String] {
        var reasons: [String] = []
        if needsDiskAccess { reasons.append("Falta el Acceso total al disco.") }
        if appIsRunning { reasons.append(Self.runningBlocker) }
        if lock.isBusy && lock.holder != Self.owner { reasons.append(lock.busyMessage()) }
        return reasons
    }

    public var canConfirm: Bool { phase == .review && leftovers != nil && blockers.isEmpty && phraseMatches }
    public var canCancel: Bool { phase == .applying }

    public var canUndo: Bool {
        phase == .result && !isUndoing && !hasUndone && !undoable.isEmpty
    }

    /// Lo movido que se puede devolver: tiene ruta en la Papelera.
    public var undoable: [UninstallItem] {
        (outcome?.moved ?? []).filter { $0.trashPath != nil && !undone.contains($0.path) }
    }

    // MARK: Abrir

    /// Abre la hoja de `target`: comprueba el permiso y lee los restos (solo lectura).
    public func begin(_ target: UninstallTarget) async {
        guard phase == .idle else { return }
        self.target = target
        leftovers = nil
        selection = []
        confirmText = ""
        error = nil
        notice = nil
        outcome = nil
        undone = []
        undoFailures = [:]
        hasUndone = false
        outcomeCask = nil
        if let reason = target.app.protectionReason {
            error = Presentacion(style: .banner, severity: .warning, message: reason)
            phase = .review
            return
        }
        phase = .loading
        await load()
    }

    /// «Comprobar de nuevo»: relee permiso y restos (p. ej. tras cerrar la app o dar el permiso).
    public func recheck() async {
        guard phase == .review || phase == .loading else { return }
        phase = .loading
        await load()
    }

    private func load() async {
        error = nil
        diskAdvice = memory.advice(app: detector.detect(), helper: helperAccess())
        guard let target else { return }
        // Sin permiso para la Papelera no se lee nada más: se explica y se espera.
        guard diskAdvice == .none else {
            leftovers = nil
            phase = .review
            return
        }
        since = Date()
        let command = Command.softwareLeftovers(app: target.app.path)
        do {
            let report = try await runner.run(command, as: SoftwareLeftovers.self).data
            // Se cerró la hoja mientras se leía: el resultado ya no interesa.
            guard phase == .loading, self.target == target else { return }
            leftovers = report
            // Nunca se marca un compartido, aunque el informe lo trajera marcado.
            selection = Set(report.leftovers.filter { $0.preselected && $0.confidence != .compartido }.map(\.path))
        } catch {
            guard phase == .loading, self.target == target else { return }
            leftovers = nil
            self.error = Self.present(error, command)
        }
        phase = .review
    }

    /// Cierra la hoja mientras aún se leen los restos y para esa lectura.
    public func cancelLoading() async {
        guard phase == .loading, let target else { return }
        await runner.cancel(.softwareLeftovers(app: target.app.path))
        dismiss()
    }

    // MARK: Casillas

    public func toggle(_ path: String) {
        guard phase == .review else { return }
        if selection.contains(path) { selection.remove(path) } else { selection.insert(path) }
    }

    public func setGroup(_ level: LeftoverConfidence, selected: Bool) {
        guard phase == .review else { return }
        let paths = (leftovers?.leftovers ?? []).filter { $0.confidence == level }.map(\.path)
        if selected { selection.formUnion(paths) } else { selection.subtract(paths) }
    }

    public func isSelected(_ path: String) -> Bool { selection.contains(path) }

    // MARK: Desinstalar

    /// Único camino a `software uninstall`: hoja en revisión, texto de confirmación y candado libre.
    public func confirm() async {
        guard canConfirm, let target, let leftovers else { return }
        guard lock.acquire(Self.owner) else {
            notice = Presentacion(style: .banner, severity: .info, message: lock.busyMessage())
            return
        }
        defer { lock.release(Self.owner) }
        phase = .applying
        since = Date()
        error = nil
        let items = leftovers.leftovers.filter { selection.contains($0.path) }.map(\.path)
        let command = Command.softwareUninstall(app: target.app.path, items: items)
        current = command
        defer { current = nil }
        do {
            let result = try await runner.run(command, as: SoftwareUninstall.self)
            outcome = Self.outcome(of: result.data)
            outcomeCask = result.data.homebrewCask
            phase = .result
        } catch BridgeError.cancelled {
            outcome = UninstallOutcome(moved: [], failed: [], skipped: [], freedBytes: 0, cancelled: true)
            phase = .result
        } catch {
            // Un error del núcleo antes de mover nada (sin permiso, app abierta, lista cambiada): vuelve a la hoja.
            self.error = Self.present(error, command)
            phase = .review
            return
        }
        await onFinished?()
    }

    /// Para el `uninstall` en curso entre ítems; lo ya movido queda en la Papelera.
    public func cancel() async {
        guard let current, phase == .applying else { return }
        await runner.cancel(current)
    }

    static func outcome(of report: SoftwareUninstall) -> UninstallOutcome {
        UninstallOutcome(
            moved: report.items.filter { $0.status == .done },
            failed: report.items.filter { $0.status == .failed },
            skipped: report.items.filter { $0.status == .skipped || $0.status == .pending },
            freedBytes: report.freedBytes ?? 0, cancelled: report.cancelled ?? false)
    }

    // MARK: Deshacer

    /// Mueve de vuelta lo movido, con las rutas que devolvió el núcleo. No escribe los metadatos de
    /// «Volver a poner» de Finder: lo que se restaura vuelve a su sitio, pero Finder no lo recuerda.
    public func undo() async {
        guard canUndo else { return }
        guard lock.acquire(Self.owner) else {
            notice = Presentacion(style: .banner, severity: .info, message: lock.busyMessage())
            return
        }
        defer { lock.release(Self.owner) }
        isUndoing = true
        defer { isUndoing = false }
        undoFailures = [:]
        let restorer = self.restorer
        let trash = home + "/.Trash/"
        for item in undoable {
            guard let from = item.trashPath else { continue }
            do {
                guard from.hasPrefix(trash), !from.contains("/../") else { throw RestoreError.notInTrash }
                guard item.path.hasPrefix("/") else { throw RestoreError.unexpectedDestination }
                let source = URL(fileURLWithPath: from)
                let destination = URL(fileURLWithPath: item.path)
                try await Task.detached { try restorer.restore(from: source, to: destination) }.value
                undone.insert(item.path)
            } catch let refusal as RestoreError {
                undoFailures[item.path] = refusal.text
            } catch {
                undoFailures[item.path] = error.localizedDescription
            }
        }
        hasUndone = undoFailures.isEmpty
        await onFinished?()
    }

    // MARK: Cerrar

    /// Cierra la hoja (no durante el `uninstall` ni el deshacer).
    public func dismiss() {
        guard phase != .applying, !isUndoing else { return }
        phase = .idle
        target = nil
        leftovers = nil
        selection = []
        confirmText = ""
        error = nil
        notice = nil
    }

    // MARK: Errores

    public nonisolated static func present(_ error: Error, _ command: Command) -> Presentacion {
        guard let bridge = error as? BridgeError else {
            return ErrorPresentation.make(.launchFailed("\(error)"), for: command)
        }
        guard case .cli(let kind, let message, _) = bridge else { return ErrorPresentation.make(bridge, for: command) }
        switch kind {
        case "app_running":
            return Presentacion(
                style: .banner, severity: .warning, message: message,
                hint: "Ciérrala tú (⌘Q) y pulsa «Comprobar de nuevo». Crewdeck no cierra tus apps.")
        case "app_protected":
            return Presentacion(style: .banner, severity: .warning, message: message)
        case "app_not_found":
            return Presentacion(
                style: .banner, severity: .warning, message: message,
                hint: "Puede que ya la hayas quitado. Actualiza la lista del Mayordomo.")
        case "needs_privileges":
            return Presentacion(
                style: .banner, severity: .danger, title: "No se pudo mover a la Papelera", message: message,
                hint: needsPrivilegesHint, canCopyDetail: true)
        case "usage":
            return Presentacion(
                style: .banner, severity: .danger, message: "La lista de restos cambió mientras la revisabas.",
                hint: "Nada se movió. Pulsa «Comprobar de nuevo» y revisa la lista otra vez. (\(message))",
                canCopyDetail: true)
        default:
            return ErrorPresentation.make(body: ErrorBody(kind: kind, message: message), for: command)
        }
    }

    /// El `.app` pasa por Finder (que pide la contraseña) cuando hace falta; esto sale si ni así se pudo.
    public nonisolated static let needsPrivilegesHint =
        "Repite y pon tu contraseña de administrador. Si no la pide: Ajustes → Automatización → Finder. "
        + "Crewdeck nunca usa sudo."
}
