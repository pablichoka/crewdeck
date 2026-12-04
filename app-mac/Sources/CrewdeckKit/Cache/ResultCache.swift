import CryptoKit
import Foundation

/// Pantallas que guardan su último resultado en disco.
public enum CacheScreen: String, CaseIterable, Sendable {
    case home, medico, cartografo, mayordomo, barrendero, mecanico

    /// Horas tras las que el resultado se marca «puede estar desactualizado» (no se reescanea solo). `nil`: la
    /// pantalla es barata y se vuelve a leer al abrirla, así que no tiene caducidad.
    public var defaultTTLHours: Int? {
        switch self {
        case .home, .medico: return nil
        case .cartografo, .mayordomo, .barrendero, .mecanico: return 24
        }
    }
}

/// Un resultado leído de la caché.
public struct CachedResult<T: Sendable>: Sendable {
    public let value: T
    public let savedAt: Date
    public let path: String?
    public let params: String
}

/// Caché de resultados en `~/Library/Caches/Crewdeck/`: un JSON por pantalla (y ruta, en Cartógrafo) con
/// `schema_version`, versión del core, fecha, parámetros y ruta. Se invalida si cambia el esquema o el core,
/// se escribe de forma atómica (temporal 0600 + `rename`) y una caché ilegible se ignora y se borra.
public final class ResultCache: @unchecked Sendable {
    public static let schemaVersion = 1
    public static let defaultMaxBytes = 64 * 1024 * 1024
    public static let defaultMaxAge: TimeInterval = 30 * 24 * 3600

    private struct Envelope<T: Codable>: Codable {
        let schemaVersion: Int
        let coreVersion: String
        let savedAt: Date
        let screen: String
        let path: String?
        let params: String
        let payload: T
    }

    public let directory: URL
    public let coreVersion: String
    private let maxBytes: Int
    private let maxAge: TimeInterval
    private let now: @Sendable () -> Date
    private let lock = NSLock()

    public init(
        directory: URL, coreVersion: String, maxBytes: Int = ResultCache.defaultMaxBytes,
        maxAge: TimeInterval = ResultCache.defaultMaxAge, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.directory = directory
        self.coreVersion = coreVersion
        self.maxBytes = maxBytes
        self.maxAge = maxAge
        self.now = now
    }

    public static var standardDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Crewdeck")
    }

    /// La caché real. La «versión del core» es la huella (ruta, tamaño y fecha) del `crewdeck` que se lanzaría:
    /// cambia al actualizar la app o el binario y no hace falta lanzar ningún proceso para conocerla.
    public static func live(locator: Locator = Locator()) -> ResultCache {
        ResultCache(directory: standardDirectory, coreVersion: fingerprint(of: locator))
    }

    static func fingerprint(of locator: Locator) -> String {
        guard let url = try? locator.locate(),
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        else { return "desconocido" }
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(size)|\(Int(mtime))"
    }

    // MARK: Lectura y escritura

    public func store<T: Codable & Sendable>(
        _ value: T, screen: CacheScreen, path: String? = nil, params: String = "", savedAt: Date? = nil
    ) {
        let envelope = Envelope(
            schemaVersion: Self.schemaVersion, coreVersion: coreVersion, savedAt: savedAt ?? now(),
            screen: screen.rawValue, path: path, params: params, payload: value)
        guard let data = try? Self.encoder.encode(envelope) else { return }
        lock.withLock {
            let fm = FileManager.default
            try? fm.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let temp = directory.appendingPathComponent(".tmp-\(UUID().uuidString)")
            guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                return
            }
            if rename(temp.path, file(screen, path).path) != 0 { try? fm.removeItem(at: temp) }
            prune()
        }
    }

    /// `nil` si no hay caché, es de otro esquema o de otro core, o no se puede leer (en ese caso se borra).
    public func load<T: Codable & Sendable>(_ type: T.Type, screen: CacheScreen, path: String? = nil)
        -> CachedResult<T>?
    {
        lock.withLock {
            let url = file(screen, path)
            guard let data = try? Data(contentsOf: url) else { return nil }
            guard let envelope = try? Self.decoder.decode(Envelope<T>.self, from: data) else {
                // Corrupta, o de un esquema cuya carga útil ya no encaja: se ignora y se reescaneará.
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            guard envelope.schemaVersion == Self.schemaVersion, envelope.coreVersion == coreVersion,
                envelope.screen == screen.rawValue, envelope.path == path
            else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            return CachedResult(value: envelope.payload, savedAt: envelope.savedAt, path: envelope.path, params: envelope.params)
        }
    }

    /// Borra toda la caché («Borrar caché» de Diagnóstico). Devuelve cuántos ficheros quitó.
    @discardableResult
    public func clear() -> Int {
        lock.withLock {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            var removed = 0
            for url in files where (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
            return removed
        }
    }

    /// Borra el resultado de una pantalla (y ruta).
    public func remove(screen: CacheScreen, path: String? = nil) {
        lock.withLock { try? FileManager.default.removeItem(at: file(screen, path)) }
    }

    /// Bytes que ocupa la caché.
    public var totalBytes: Int {
        lock.withLock { entries().reduce(0) { $0 + $1.size } }
    }

    // MARK: Interno

    private func file(_ screen: CacheScreen, _ path: String?) -> URL {
        guard let path else { return directory.appendingPathComponent("\(screen.rawValue).json") }
        let digest = SHA256.hash(data: Data(path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(screen.rawValue)-\(digest).json")
    }

    private struct Item {
        let url: URL
        let size: Int
        let modified: Date
    }

    private func entries() -> [Item] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return Item(url: url, size: values.fileSize ?? 0, modified: values.contentModificationDate ?? .distantPast)
        }
    }

    /// Quita lo caducado (y temporales huérfanos) y, si aún pasa del límite, lo más antiguo primero.
    /// Se llama con el candado tomado.
    private func prune() {
        let fm = FileManager.default
        let limit = now().addingTimeInterval(-maxAge)
        var kept: [Item] = []
        for item in entries() {
            if item.modified < limit { try? fm.removeItem(at: item.url) } else { kept.append(item) }
        }
        var total = kept.reduce(0) { $0 + $1.size }
        for item in kept.sorted(by: { $0.modified < $1.modified }) where total > maxBytes {
            try? fm.removeItem(at: item.url)
            total -= item.size
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Caducidad por pantalla: `UserDefaults` `crewdeck.cache.ttlHours.<pantalla>` (horas) o el valor por defecto.
public struct CacheTTL: @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public static func key(_ screen: CacheScreen) -> String { "crewdeck.cache.ttlHours.\(screen.rawValue)" }

    /// `nil`: sin caducidad (la pantalla se relee al abrirla).
    public func hours(_ screen: CacheScreen) -> Int? {
        if defaults.object(forKey: Self.key(screen)) != nil {
            let hours = defaults.integer(forKey: Self.key(screen))
            return hours > 0 ? hours : nil
        }
        return screen.defaultTTLHours
    }

    public func isStale(_ savedAt: Date, screen: CacheScreen, now: Date = Date()) -> Bool {
        guard let hours = hours(screen) else { return false }
        return now.timeIntervalSince(savedAt) > Double(hours) * 3600
    }
}

/// «analizado hace 26 minutos»
public enum Ago {
    public static func text(from date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        switch seconds {
        case ..<60: return "hace unos segundos"
        case ..<3600: return unit(seconds / 60, "minuto")
        case ..<86_400: return unit(seconds / 3600, "hora")
        default: return unit(seconds / 86_400, "día")
        }
    }

    private static func unit(_ n: Int, _ name: String) -> String {
        "hace \(n) \(name)\(n == 1 ? "" : "s")"
    }
}
