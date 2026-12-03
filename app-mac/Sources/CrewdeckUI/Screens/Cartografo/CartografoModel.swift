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
    }

    public let runner: any CrewdeckRunning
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

    /// `scan_status` parcial → aviso; no disponible → peligro (3.7).
    public var scanNotice: Presentacion? {
        switch current?.data.scanStatus {
        case .partial?:
            return Presentacion(
                style: .banner, severity: .warning,
                message: "El análisis quedó incompleto: hay carpetas que no se pudieron leer, así que los tamaños pueden ser mayores.")
        case .unavailable?:
            return Presentacion(style: .banner, severity: .danger, message: "No hay datos de esta carpeta.")
        default:
            return nil
        }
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

    /// Abre una ruta; si ya se analizó en esta sesión no se repite (`force` la repite).
    public func open(_ path: String, force: Bool = false) async {
        guard !isLoading else { return }
        if !force, analyses[path] != nil {
            show(path)
            return
        }
        let command = Command.analyze(path: path)
        phase = .loading(path: path, since: Date())
        defer { if case .loading = phase { phase = currentPath == nil ? .idle : .loaded } }
        do {
            let outcome = try await runner.run(command, as: Analyze.self)
            analyses[path] = Analysis(data: outcome.data, at: Date())
            show(path)
        } catch let bridge as BridgeError {
            fail(path, ErrorPresentation.make(bridge, for: command))
        } catch {
            fail(path, ErrorPresentation.make(.launchFailed("\(error)"), for: command))
        }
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
