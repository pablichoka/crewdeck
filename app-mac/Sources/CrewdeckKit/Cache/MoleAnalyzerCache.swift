import Foundation

/// Caché del analizador de Mole (`~/.cache/mole/analyzer/<xxh64(ruta) en hex>.cache`).
///
/// Por qué existe: Mole solo da por buena una entrada si la fecha de modificación de SU carpeta no cambió. Mover algo
/// a la Papelera desde Crewdeck cambia la carpeta padre, pero no las de más arriba: sus totales (y, si una carpeta
/// intermedia no cambió, también la lista de lo que contiene) siguen pasando la comprobación hasta que caduca la
/// entrada (7 días). El Mole interactivo lo resuelve con `invalidateCacheAncestry` al borrar; Crewdeck mueve por su
/// cuenta, así que hace lo mismo: borra solo la entrada de cada carpeta de la cadena (nunca el resto de la caché).
///
/// Acopla con el formato de Mole (nombre = xxHash64 de la ruta, `cacheSchemaVersion` 14 en Mole 1.75). Si cambia,
/// no borra nada (no rompe) y el Cartógrafo se defiende además quitando de la lista lo que ya no existe en disco.
public struct MoleAnalyzerCache: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// `<home>/.cache/mole/analyzer`
    public static func live(home: String = NSHomeDirectory()) -> MoleAnalyzerCache {
        MoleAnalyzerCache(directory: URL(fileURLWithPath: home).appendingPathComponent(".cache/mole/analyzer", isDirectory: true))
    }

    public func fileURL(for path: String) -> URL {
        directory.appendingPathComponent(String(Self.xxh64(Array(path.utf8)), radix: 16) + ".cache")
    }

    /// La ruta y todas las carpetas por encima (sin repetir). Se prueban la ruta tal cual y con enlaces resueltos.
    public static func chain(of path: String) -> [String] {
        var result: [String] = []
        var dir = URL(fileURLWithPath: path).standardizedFileURL.path
        while !result.contains(dir) {
            result.append(dir)
            dir = (dir as NSString).deletingLastPathComponent
            if dir.isEmpty { break }
        }
        return result
    }

    /// Borra la entrada de cada ruta y de todas sus carpetas superiores. Devuelve cuántos ficheros borró.
    @discardableResult
    public func invalidateAncestry(of paths: [String]) -> Int {
        var targets: [String] = []
        for path in paths {
            for candidate in [path, URL(fileURLWithPath: path).resolvingSymlinksInPath().path] {
                for dir in Self.chain(of: candidate) where !targets.contains(dir) { targets.append(dir) }
            }
        }
        var removed = 0
        for target in targets {
            let url = fileURL(for: target)
            if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    // MARK: xxHash64 (semilla 0)

    private static let p1: UInt64 = 11_400_714_785_074_694_791
    private static let p2: UInt64 = 14_029_467_366_897_019_727
    private static let p3: UInt64 = 1_609_587_929_392_839_161
    private static let p4: UInt64 = 9_650_029_242_287_828_579
    private static let p5: UInt64 = 2_870_177_450_012_600_261

    private static func rotl(_ x: UInt64, _ r: UInt64) -> UInt64 { (x << r) | (x >> (64 - r)) }
    private static func round(_ acc: UInt64, _ input: UInt64) -> UInt64 { rotl(acc &+ input &* p2, 31) &* p1 }
    private static func merge(_ acc: UInt64, _ value: UInt64) -> UInt64 { (acc ^ round(0, value)) &* p1 &+ p4 }

    private static func read64(_ b: [UInt8], _ i: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[i + $1]) << UInt64(8 * $1) }
    }

    private static func read32(_ b: [UInt8], _ i: Int) -> UInt64 {
        (0..<4).reduce(UInt64(0)) { $0 | UInt64(b[i + $1]) << UInt64(8 * $1) }
    }

    public static func xxh64(_ bytes: [UInt8]) -> UInt64 {
        var i = 0
        var h: UInt64
        if bytes.count >= 32 {
            var v1 = p1 &+ p2
            var v2 = p2
            var v3: UInt64 = 0
            var v4 = 0 &- p1
            while i + 32 <= bytes.count {
                v1 = round(v1, read64(bytes, i))
                v2 = round(v2, read64(bytes, i + 8))
                v3 = round(v3, read64(bytes, i + 16))
                v4 = round(v4, read64(bytes, i + 24))
                i += 32
            }
            h = rotl(v1, 1) &+ rotl(v2, 7) &+ rotl(v3, 12) &+ rotl(v4, 18)
            h = merge(h, v1)
            h = merge(h, v2)
            h = merge(h, v3)
            h = merge(h, v4)
        } else {
            h = p5
        }
        h = h &+ UInt64(bytes.count)
        while i + 8 <= bytes.count {
            h ^= round(0, read64(bytes, i))
            h = rotl(h, 27) &* p1 &+ p4
            i += 8
        }
        if i + 4 <= bytes.count {
            h ^= read32(bytes, i) &* p1
            h = rotl(h, 23) &* p2 &+ p3
            i += 4
        }
        while i < bytes.count {
            h ^= UInt64(bytes[i]) &* p5
            h = rotl(h, 11) &* p1
            i += 1
        }
        h ^= h >> 33
        h = h &* p2
        h ^= h >> 29
        h = h &* p3
        h ^= h >> 32
        return h
    }
}
