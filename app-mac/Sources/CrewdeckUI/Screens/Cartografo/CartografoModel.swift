import AppKit
import CrewdeckKit
import Foundation
import Observation

/// «Mostrar en Finder»; las pruebas ponen uno falso.
@MainActor
public protocol FinderRevealing {
    func reveal(_ urls: [URL])
}

struct WorkspaceFinder: FinderRevealing {
    func reveal(_ urls: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(urls) }
}

/// Modelo de `CartografoScreen` (`analyze`, 3.7). Guarda cada análisis en memoria por ruta durante la sesión.
@Observable @MainActor
public final class CartografoModel {
    public enum Phase: Equatable {
        case idle
        case loading(path: String, since: Date)
        case loaded
    }

    public enum Tab: Equatable { case entries, large }

    public struct Crumb: Equatable {
        public let title: String
        public let path: String
    }

    public struct Analysis: Sendable {
        public let data: Analyze
        public let at: Date
        /// Acceso Completo al Disco que había al analizar (`nil`: no se sabe, p. ej. caché de una versión vieja).
        public let accessAtScan: DiskAccess?

        public init(data: Analyze, at: Date, accessAtScan: DiskAccess? = nil) {
            self.data = data
            self.at = at
            self.accessAtScan = accessAtScan
        }
    }

    /// Parámetros guardados junto al análisis en la caché: incluyen la sonda de entonces.
    static func cacheParams(_ access: DiskAccess?) -> String {
        switch access {
        case .granted?: return "analyze|fda=granted"
        case .denied?: return "analyze|fda=denied"
        case .unknown?: return "analyze|fda=unknown"
        case nil: return "analyze"
        }
    }

    static func access(fromParams params: String) -> DiskAccess? {
        switch params {
        case "analyze|fda=granted": return .granted
        case "analyze|fda=denied": return .denied
        case "analyze|fda=unknown": return .unknown
        default: return nil
        }
    }

    public let runner: any CrewdeckRunning
    /// Caché de disco y su caducidad (`nil` en pruebas que no la usan).
    @ObservationIgnored public var cache: ResultCache?
    @ObservationIgnored public var ttl = CacheTTL()
    /// Estado del Acceso Completo al Disco (lo comparte con Inicio); decide cómo se explica un análisis parcial.
    @ObservationIgnored public var onboarding: OnboardingModel?
    /// Carpeta del botón «Analizar mi carpeta personal».
    public var homeDirectory = NSHomeDirectory()
    public var finder: any FinderRevealing = WorkspaceFinder()
    /// «Mover a la Papelera…» (I-07); la hoja y las filas movidas.
    public var trash = TrashAction()

    public private(set) var currentPath: String?
    public private(set) var phase: Phase = .idle
    public private(set) var analyses: [String: Analysis] = [:]
    public private(set) var error: Presentacion?
    public private(set) var failedPath: String?
    public var tab: Tab = .entries
    public var selection: Set<String> = []
    /// Solo para las capturas: fila cuya burbuja se muestra sin ratón.
    public var forcedHoverPath: String?
    /// Solo para las capturas: `ImageRenderer` no dibuja `ScrollView`, así que la lista va sin él.
    public var staticRender = false

    public init(runner: any CrewdeckRunning) {
        self.runner = runner
    }

    public var current: Analysis? { currentPath.flatMap { analyses[$0] } }
    public var isLoading: Bool { if case .loading = phase { return true } else { return false } }

    /// `scan_status` parcial → aviso (solo si falta algo recuperable); no disponible → peligro (3.7).
    public var scanNotice: Presentacion? {
        switch current?.data.scanStatus {
        case .partial?:
            guard let partial else { return nil }
            return Presentacion(style: .banner, severity: partial.severity, message: partial.message)
        case .unavailable?:
            return Presentacion(style: .banner, severity: .danger, message: "No hay datos de esta carpeta.")
        default:
            return nil
        }
    }

    /// Por qué el análisis actual está incompleto y qué carpetas faltan.
    public struct Partial: Equatable {
        public enum Kind: Equatable {
            /// Faltan carpetas protegidas y la sonda dice que no hay Acceso Completo al Disco.
            case needsAccess
            /// Hay Acceso Completo al Disco, pero macOS sigue protegiendo carpetas (son del sistema): no es culpa del permiso.
            case systemProtected
            /// Errores puntuales: reintentar suele bastar.
            case retryable
            /// Mole dijo «parcial» pero no se encontró ninguna carpeta ilegible (algo cambió durante el análisis).
            case unexplained
            /// Se analizó sin Acceso Completo al Disco y ahora la sonda dice que sí: el resultado es de antes del permiso.
            case outdated
        }
        public let kind: Kind
        /// Las carpetas que faltan por motivo recuperable o de sistema (sin las que no existen).
        public let folders: [Unread]
        /// Las que no existen o son de otro usuario: no se arreglan y no se avisan.
        public let ignored: Int

        public var severity: Presentacion.Severity {
            switch kind {
            case .needsAccess, .retryable, .outdated: return .warning
            case .systemProtected, .unexplained: return .info
            }
        }

        public var message: String {
            let n = folders.count
            let count = n == 1 ? "1 carpeta" : "\(n) carpetas"
            switch kind {
            case .needsAccess:
                return "El análisis quedó incompleto: macOS no deja leer \(count) porque falta el Acceso Completo al Disco. Los tamaños pueden ser mayores."
            case .systemProtected:
                return "\(count.prefix(1).uppercased() + count.dropFirst()) siguen protegidas por macOS aunque Crewdeck tiene Acceso Completo al Disco: son carpetas del sistema y no se pueden leer."
            case .retryable:
                return "El análisis quedó incompleto: \(count) dieron un error al leerlas. Reintentar solo esas suele bastar."
            case .outdated:
                return "Este análisis es anterior al Acceso Completo al Disco: \(count) no se pudieron leer entonces y ahora sí se pueden. Reintenta solo esas o vuelve a analizar."
            case .unexplained:
                return "Mole marcó el análisis como incompleto, pero no hay ninguna carpeta ilegible: probablemente algo cambió mientras se analizaba. Vuelve a analizar si te importa el tamaño exacto."
            }
        }

        /// Hay algo que un reintento parcial puede arreglar.
        public var canRetry: Bool { kind != .unexplained && !folders.isEmpty }
    }

    /// `nil` si el análisis es completo o solo faltan carpetas que no existen o son de otro usuario.
    public var partial: Partial? {
        guard let analysis = current, analysis.data.scanStatus == .partial else { return nil }
        let data = analysis.data
        let fda = onboarding?.access
        let relevant = data.unread.filter { $0.reason == .permission || $0.reason == .error }
        let ignored = data.unread.count - relevant.count
        if data.unread.isEmpty { return Partial(kind: .unexplained, folders: [], ignored: 0) }
        if relevant.isEmpty { return nil }
        let blocked = relevant.contains { $0.reason == .permission }
        // Con el permiso concedido ahora, un resultado de antes de concederlo (o de origen desconocido) no
        // prueba que las carpetas sigan protegidas: se marca obsoleto.
        let outdated = blocked && fda == .granted && analysis.accessAtScan != .granted
        let kind: Partial.Kind =
            !blocked ? .retryable : outdated ? .outdated : (fda == .granted ? .systemProtected : .needsAccess)
        return Partial(kind: kind, folders: relevant, ignored: ignored)
    }

    /// Chip de estado: un análisis «parcial» solo por carpetas inexistentes cuenta como completo.
    public var displayStatus: ScanStatus? {
        guard let status = current?.data.scanStatus else { return nil }
        return status == .partial && partial == nil ? .complete : status
    }

    /// El resultado en pantalla supera su caducidad: se avisa, no se vuelve a analizar solo.
    public var isStale: Bool {
        guard let at = current?.at else { return false }
        return ttl.isStale(at, screen: .cartografo)
    }

    public var breadcrumbs: [Crumb] {
        guard let path = currentPath else { return [] }
        let home = homeDirectory
        var crumbs: [Crumb] = []
        var walk = ""
        let inHome = path == home || path.hasPrefix(home + "/")
        if inHome { crumbs.append(Crumb(title: "~", path: home)); walk = home }
        let rest = inHome ? String(path.dropFirst(home.count)) : path
        for part in rest.split(separator: "/") {
            walk += "/" + part
            crumbs.append(Crumb(title: String(part), path: walk))
        }
        if crumbs.isEmpty { crumbs.append(Crumb(title: "/", path: "/")) }
        return crumbs
    }

    public var parentPath: String? {
        guard let path = currentPath, path != "/" else { return nil }
        return (path as NSString).deletingLastPathComponent
    }

    /// Entradas y ficheros grandes sin repetir y con su tamaño, para la barra de selección.
    public var selectedItems: [(path: String, size: Int)] {
        guard let data = current?.data else { return [] }
        var seen = Set<String>()
        var result: [(String, Int)] = []
        let all = data.entries.map { ($0.path, $0.sizeBytes) } + (data.largeFiles ?? []).map { ($0.path, $0.sizeBytes) }
        for (path, size) in all where selection.contains(path) && seen.insert(path).inserted { result.append((path, size)) }
        return result
    }

    public var selectedBytes: Int { selectedItems.reduce(0) { $0 + $1.size } }

    // MARK: Acciones

    public func analyzeHome() async { await open(homeDirectory) }

    /// Abre una ruta; si ya se analizó en esta sesión o hay un resultado guardado en disco no se repite
    /// (`force` la repite).
    public func open(_ path: String, force: Bool = false) async {
        guard !isLoading else { return }
        if !force, analyses[path] == nil, let cached = cache?.load(Analyze.self, screen: .cartografo, path: path) {
            analyses[path] = Analysis(
                data: cached.value, at: cached.savedAt, accessAtScan: Self.access(fromParams: cached.params))
        }
        if !force, analyses[path] != nil {
            show(path)
            if let cache { cache.store(path, screen: .cartografo) }
            return
        }
        let command = Command.analyze(path: path)
        phase = .loading(path: path, since: Date())
        defer { if case .loading = phase { phase = currentPath == nil ? .idle : .loaded } }
        do {
            let outcome = try await runner.run(command, as: Analyze.self)
            analyses[path] = Analysis(data: outcome.data, at: Date(), accessAtScan: onboarding?.access)
            persist(path)
            show(path)
        } catch let bridge as BridgeError {
            fail(path, ErrorPresentation.make(bridge, for: command))
        } catch {
            fail(path, ErrorPresentation.make(.launchFailed("\(error)"), for: command))
        }
    }

    /// Al abrir la pantalla: la última carpeta analizada, tal como se guardó, sin lanzar nada.
    public func restoreLast() {
        guard currentPath == nil, let cache,
            let last = cache.load(String.self, screen: .cartografo),
            let cached = cache.load(Analyze.self, screen: .cartografo, path: last.value)
        else { return }
        analyses[last.value] = Analysis(
            data: cached.value, at: cached.savedAt, accessAtScan: Self.access(fromParams: cached.params))
        show(last.value)
    }

    private func persist(_ path: String) {
        guard let cache, let analysis = analyses[path] else { return }
        cache.store(
            analysis.data, screen: .cartografo, path: path, params: Self.cacheParams(analysis.accessAtScan), savedAt: analysis.at)
        cache.store(path, screen: .cartografo)
    }

    public struct RetryProgress: Equatable, Sendable {
        public let done: Int
        public let total: Int
    }

    /// Cuántas carpetas lleva el reintento en curso y de cuántas (`nil` si no hay ninguno).
    public private(set) var retryProgress: RetryProgress?

    /// «Reintentar solo lo que falló»: reanaliza únicamente las carpetas no leídas del análisis actual y suma el
    /// resultado al que ya hay, sin repetir el resto. Una que vuelva a fallar sigue en la lista.
    public func retryUnread() async {
        guard !isLoading, retryProgress == nil, let path = currentPath, let analysis = analyses[path] else { return }
        let targets = analysis.data.retryableUnread
        guard !targets.isEmpty else { return }
        var results: [String: Analyze] = [:]
        retryProgress = RetryProgress(done: 0, total: targets.count)
        defer { retryProgress = nil }
        for (index, target) in targets.enumerated() {
            if let sub = try? await runner.run(.analyze(path: target.path), as: Analyze.self).data {
                results[target.path] = sub
            }
            retryProgress = RetryProgress(done: index + 1, total: targets.count)
        }
        // El usuario pudo moverse de carpeta mientras tanto: se fusiona en la que se analizó.
        guard let base = analyses[path] else { return }
        // Lo releído lo fue con el permiso de ahora; si no hay sonda, se conserva lo anterior.
        analyses[path] = Analysis(
            data: base.data.merging(retried: results), at: base.at, accessAtScan: onboarding?.access ?? base.accessAtScan)
        persist(path)
    }

    public func goUp() async {
        if let parent = parentPath { await open(parent) }
    }

    /// ⌘R y «Volver a analizar».
    public func refresh() async {
        if let path = currentPath { await open(path, force: true) }
    }

    public func retry() async {
        if let path = failedPath { await open(path, force: true) }
    }

    /// Cancela una lectura en curso (I-06 lo permite en lecturas).
    public func cancel() async {
        guard case .loading(let path, _) = phase else { return }
        await runner.cancel(.analyze(path: path))
    }

    public func toggle(_ path: String) {
        if !selection.insert(path).inserted { selection.remove(path) }
    }

    public func revealSelection() {
        finder.reveal(selectedItems.map { URL(fileURLWithPath: $0.path) })
    }

    private func show(_ path: String) {
        currentPath = path
        selection = []
        error = nil
        failedPath = nil
        phase = .loaded
    }

    private func fail(_ path: String, _ presentation: Presentacion) {
        error = presentation
        failedPath = path
    }
}
