import Foundation
import Observation

/// Mueve un elemento a la Papelera. La real es `FileManager.trashItem` (I-07); las pruebas usan una falsa.
public protocol Trasher: Sendable {
    func trash(_ url: URL) throws
}

/// La ruta ya no existe: no es un fallo, el objetivo (que no esté) ya se cumple.
public struct TrashAlreadyGone: Error, Equatable, Sendable {
    public let path: String
    public init(path: String) { self.path = path }
}

public struct FileManagerTrasher: Trasher {
    public init() {}

    private static func exists(_ path: String) -> Bool {
        // `attributesOfItem` no sigue enlaces: un enlace roto también cuenta como existente.
        (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    public func trash(_ url: URL) throws {
        guard Self.exists(url.path) else { throw TrashAlreadyGone(path: url.path) }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            // Si falló porque desapareció entre medias (otro proceso, Finder), tampoco es un fallo.
            if !Self.exists(url.path) { throw TrashAlreadyGone(path: url.path) }
            throw error
        }
    }
}

public enum TrashRefusal: Error, Equatable, Sendable {
    case notAbsolute
    case outsideHome
    case isHome
    case isAnalyzedRoot
    case protectedLibrary

    public var text: String {
        switch self {
        case .notAbsolute: return "La ruta no es absoluta."
        case .outsideHome: return "Solo se puede mover a la Papelera lo que está dentro de tu carpeta personal."
        case .isHome: return "No se mueve tu carpeta personal."
        case .isAnalyzedRoot: return "No se mueve la carpeta que estás analizando."
        case .protectedLibrary: return "Lo de ~/Library no se mueve a la Papelera, salvo el contenido de Caches y Logs."
        }
    }
}

/// Qué se puede mover a la Papelera (I-07): solo dentro de `$HOME`, nunca `$HOME` ni la carpeta analizada
/// (ni una que la contenga) y nada de `~/Library` salvo lo de dentro de `Caches` y `Logs` (recuperable; esas dos
/// carpetas en sí tampoco), también si se llega con `..` o por un enlace simbólico. Compara sin distinguir mayúsculas: ante la duda, rechaza.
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

    /// Ruta con los enlaces simbólicos resueltos componente a componente, de modo que `enlace/..` sube desde el
    /// destino real y no desde el enlace.
    static func resolve(_ path: String) -> String {
        var done: [String] = []
        var pending = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init).reversed().map { $0 }
        var hops = 0
        while let part = pending.popLast() {
            if part == "." { continue }
            if part == ".." { _ = done.popLast(); continue }
            let candidate = "/" + (done + [part]).joined(separator: "/")
            if hops < 40, let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: candidate) {
                hops += 1
                if dest.hasPrefix("/") { done = [] }
                pending.append(contentsOf: dest.split(separator: "/", omittingEmptySubsequences: true).map(String.init).reversed())
            } else {
                done.append(part)
            }
        }
        return "/" + done.joined(separator: "/")
    }

    /// `~/Library` (o dentro) que no sea el interior de `Caches` o `Logs`.
    private func isProtectedLibrary(_ target: String, homes: [String]) -> Bool {
        for home in homes {
            let library = home + "/library"
            guard target == library || target.hasPrefix(library + "/") else { continue }
            let allowed = [library + "/caches/", library + "/logs/"]
            if !allowed.contains(where: { target.hasPrefix($0) }) { return true }
        }
        return false
    }

    public func check(_ path: String) throws {
        guard path.hasPrefix("/") else { throw TrashRefusal.notAbsolute }
        let target = Self.normalize(path).lowercased()
        let home = self.home.lowercased()
        if target == home { throw TrashRefusal.isHome }
        guard target.hasPrefix(home + "/") else { throw TrashRefusal.outsideHome }
        // Con enlaces resueltos (también `enlace/../x`): si acaba en `~/Library`, se rechaza. Se prueba contra
        // la carpeta personal tal cual y resuelta (en `/var` real es `/private/var`).
        let real = Self.resolve(path).lowercased()
        let homes = Array(Set([home, Self.resolve(self.home).lowercased()]))
        if isProtectedLibrary(target, homes: homes) || isProtectedLibrary(real, homes: homes) {
            throw TrashRefusal.protectedLibrary
        }
        if let root = root?.lowercased(), target == root || root.hasPrefix(target + "/") {
            throw TrashRefusal.isAnalyzedRoot
        }
    }
}

/// Estado de «Mover a la Papelera…» del Cartógrafo: hoja, ejecución y resultado.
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
    /// Cuánto se queda un aviso informativo antes de irse solo (los de error y peligro no se van solos).
    public var noticeLifetime: Duration = .seconds(6)

    public private(set) var pending: Pending?
    /// Lo que se movió a la Papelera en la última confirmación.
    public private(set) var moved: Set<String> = []
    /// Lo que ya no existía al confirmar (no es un fallo: ya estaba fuera).
    public private(set) var gone: Set<String> = []
    public private(set) var failures: [String: String] = [:]
    public private(set) var notice: Presentacion?
    public private(set) var isRunning = false
    @ObservationIgnored private var noticeClock: Task<Void, Never>?

    public init(trasher: any Trasher = FileManagerTrasher(), home: String = NSHomeDirectory(), lock: DestructiveLock = .shared) {
        self.trasher = trasher
        self.home = home
        self.lock = lock
    }

    /// Muestra un aviso; los informativos se retiran solos.
    private func show(_ presentation: Presentacion?) {
        noticeClock?.cancel()
        notice = presentation
        guard let presentation, presentation.severity == .info else { return }
        let lifetime = noticeLifetime
        noticeClock = Task { [weak self] in
            try? await Task.sleep(for: lifetime)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    /// Cierra el aviso (la «x» del banner).
    public func dismissNotice() { show(nil) }

    /// Abre la hoja si todo lo marcado se puede mover; si algo no, no se mueve nada y se explica por qué.
    public func request(items: [(path: String, size: Int)], root: String?) {
        show(nil)
        guard !items.isEmpty, !isRunning else { return }
        let policy = TrashPolicy(home: home, root: root)
        for item in items {
            do { try policy.check(item.path) } catch let refusal as TrashRefusal {
                show(
                    Presentacion(
                        style: .banner, severity: .warning,
                        message: "No se puede mover «\((item.path as NSString).lastPathComponent)» a la Papelera.", hint: refusal.text))
                return
            } catch { return }
        }
        pending = Pending(
            items: items.map { Item(path: $0.path, size: $0.size) },
            summary: ConfirmSummary.trash(items, home: home), root: root)
    }

    public func dismiss() { pending = nil }

    /// Olvida el resultado anterior (al cambiar de carpeta o volver a analizar).
    public func clearMoved() {
        moved = []
        gone = []
        failures = [:]
        show(nil)
    }

    /// Texto del fallo de un elemento: su nombre, la ruta completa y el motivo del sistema (copiable entero).
    static func failureText(path: String, error: Error) -> String {
        let name = (path as NSString).lastPathComponent
        let ns = error as NSError
        var reason = error.localizedDescription
        if ns.domain != "CrewdeckKit.TrashRefusal", !(error is TrashRefusal) {
            reason += " [\(ns.domain) \(ns.code)]"
            if let file = ns.userInfo[NSFilePathErrorKey] as? String, file != path { reason += " (el sistema nombra: \(file))" }
        }
        return "«\(name)» (\(path)): \(reason)"
    }

    /// Mueve lo de la hoja; devuelve las rutas que ya no están (movidas o que ya no existían). Una sola destructiva a la vez (I-06).
    @discardableResult
    public func confirm() async -> Set<String> {
        guard let pending, !isRunning else { return [] }
        self.pending = nil
        guard lock.acquire("Cartógrafo") else {
            show(Presentacion(style: .banner, severity: .info, message: lock.busyMessage()))
            return []
        }
        defer { lock.release("Cartógrafo") }
        isRunning = true
        defer { isRunning = false }
        let policy = TrashPolicy(home: home, root: pending.root)
        let trasher = self.trasher
        var done: Set<String> = []
        var absent: Set<String> = []
        var failed: [String: String] = [:]
        for item in pending.items {
            do {
                try policy.check(item.path)
                let url = URL(fileURLWithPath: item.path)
                try await Task.detached { try trasher.trash(url) }.value
                done.insert(item.path)
            } catch let refusal as TrashRefusal {
                failed[item.path] = "«\((item.path as NSString).lastPathComponent)» (\(item.path)): \(refusal.text)"
            } catch is TrashAlreadyGone {
                absent.insert(item.path)
            } catch {
                failed[item.path] = Self.failureText(path: item.path, error: error)
            }
        }
        moved = done
        gone = absent
        failures = failed
        let removed = done.union(absent)
        if failed.isEmpty {
            show(Self.successNotice(moved: done.count, gone: absent.count, names: pending.items.filter { absent.contains($0.path) }))
        } else {
            let total = pending.items.count
            let first = failed.keys.sorted().first.map { (($0 as NSString).lastPathComponent) } ?? ""
            let message =
                total == 1
                ? "No se pudo mover «\(first)» a la Papelera."
                : "No se pudieron mover \(failed.count) de \(total) elementos."
            show(
                Presentacion(
                    style: .banner, severity: .danger, message: message,
                    hint: failed.keys.sorted().compactMap { failed[$0] }.joined(separator: "\n"), canCopyDetail: true))
        }
        return removed
    }

    static func successNotice(moved: Int, gone: Int, names: [Item]) -> Presentacion {
        var parts: [String] = []
        if moved > 0 { parts.append(moved == 1 ? "1 elemento movido a la Papelera." : "\(moved) elementos movidos a la Papelera.") }
        if gone > 0 {
            let who = names.count == 1 ? "«\((names[0].path as NSString).lastPathComponent)» ya no estaba" : "\(gone) elementos ya no estaban"
            parts.append("\(who): se ha quitado de la lista.")
        }
        if moved > 0 { parts.append("Puedes recuperarlos desde la Papelera.") }
        return Presentacion(style: .banner, severity: .info, message: parts.joined(separator: " "))
    }
}
