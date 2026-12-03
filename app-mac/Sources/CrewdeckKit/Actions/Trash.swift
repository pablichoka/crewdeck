import Foundation
import Observation

/// Mueve un elemento a la Papelera. La real es `FileManager.trashItem` (I-07); las pruebas usan una falsa.
public protocol Trasher: Sendable {
    func trash(_ url: URL) throws
}

public struct FileManagerTrasher: Trasher {
    public init() {}

    public func trash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}

public enum TrashRefusal: Error, Equatable, Sendable {
    case notAbsolute
    case outsideHome
    case isHome
    case isAnalyzedRoot

    public var text: String {
        switch self {
        case .notAbsolute: return "La ruta no es absoluta."
        case .outsideHome: return "Solo se puede mover a la Papelera lo que está dentro de tu carpeta personal."
        case .isHome: return "No se mueve tu carpeta personal."
        case .isAnalyzedRoot: return "No se mueve la carpeta que estás analizando."
        }
    }
}

/// Qué se puede mover a la Papelera (I-07): solo dentro de `$HOME`, nunca `$HOME` ni la carpeta analizada
/// (ni una que la contenga). Compara sin distinguir mayúsculas: ante la duda, rechaza.
public struct TrashPolicy: Sendable {
    public let home: String
    public let root: String?

    public init(home: String = NSHomeDirectory(), root: String?) {
        self.home = Self.normalize(home)
        self.root = root.map(Self.normalize)
    }

    static func normalize(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    public func check(_ path: String) throws {
        guard path.hasPrefix("/") else { throw TrashRefusal.notAbsolute }
        let target = Self.normalize(path).lowercased()
        let home = self.home.lowercased()
        if target == home { throw TrashRefusal.isHome }
        guard target.hasPrefix(home + "/") else { throw TrashRefusal.outsideHome }
        if let root = root?.lowercased(), target == root || root.hasPrefix(target + "/") {
            throw TrashRefusal.isAnalyzedRoot
        }
    }
}

/// Estado de «Mover a la Papelera…» del Cartógrafo: hoja, ejecución y filas movidas.
@Observable @MainActor
public final class TrashAction {
    public struct Pending: Equatable, Sendable {
        public let items: [Item]
        public let summary: ConfirmSummary
        public let root: String?
    }

    public struct Item: Equatable, Sendable {
        public let path: String
        public let size: Int
    }

    public var trasher: any Trasher
    public var home: String
    public let lock: DestructiveLock

    public private(set) var pending: Pending?
    public private(set) var moved: Set<String> = []
    public private(set) var failures: [String: String] = [:]
    public private(set) var notice: Presentacion?
    public private(set) var isRunning = false

    public init(trasher: any Trasher = FileManagerTrasher(), home: String = NSHomeDirectory(), lock: DestructiveLock = .shared) {
        self.trasher = trasher
        self.home = home
        self.lock = lock
    }

    /// Abre la hoja si todo lo marcado se puede mover; si algo no, no se mueve nada y se explica por qué.
    public func request(items: [(path: String, size: Int)], root: String?) {
        notice = nil
        guard !items.isEmpty, !isRunning else { return }
        let policy = TrashPolicy(home: home, root: root)
        for item in items {
            do { try policy.check(item.path) } catch let refusal as TrashRefusal {
                notice = Presentacion(
                    style: .banner, severity: .warning,
                    message: "No se puede mover «\((item.path as NSString).lastPathComponent)» a la Papelera.", hint: refusal.text)
                return
            } catch { return }
        }
        pending = Pending(
            items: items.map { Item(path: $0.path, size: $0.size) },
            summary: ConfirmSummary.trash(items, home: home), root: root)
    }

    public func dismiss() { pending = nil }

    /// Olvida las filas movidas (al volver a analizar ya no salen).
    public func clearMoved() {
        moved = []
        failures = [:]
        notice = nil
    }

    /// Mueve lo de la hoja; devuelve las rutas movidas. Una sola destructiva a la vez (I-06).
    @discardableResult
    public func confirm() async -> Set<String> {
        guard let pending, !isRunning else { return [] }
        self.pending = nil
        guard lock.acquire("Cartógrafo") else {
            notice = Presentacion(style: .banner, severity: .info, message: lock.busyMessage())
            return []
        }
        defer { lock.release("Cartógrafo") }
        isRunning = true
        defer { isRunning = false }
        let policy = TrashPolicy(home: home, root: pending.root)
        let trasher = self.trasher
        var done: Set<String> = []
        var failed: [String: String] = [:]
        for item in pending.items {
            do {
                try policy.check(item.path)
                let url = URL(fileURLWithPath: item.path)
                try await Task.detached { try trasher.trash(url) }.value
                done.insert(item.path)
            } catch let refusal as TrashRefusal {
                failed[item.path] = refusal.text
            } catch {
                failed[item.path] = error.localizedDescription
            }
        }
        moved.formUnion(done)
        failures.merge(failed) { _, new in new }
        for path in done { failures[path] = nil }
        if failed.isEmpty {
            let noun = done.count == 1 ? "1 elemento movido" : "\(done.count) elementos movidos"
            notice = Presentacion(
                style: .banner, severity: .info,
                message: "\(noun) a la Papelera. Puedes recuperarlos desde ella. Vuelve a analizar para ver el espacio nuevo.")
        } else {
            notice = Presentacion(
                style: .banner, severity: .danger,
                message: "No se pudieron mover \(failed.count) de \(pending.items.count) elementos.",
                hint: failed.values.sorted().first, canCopyDetail: true)
        }
        return done
    }
}
