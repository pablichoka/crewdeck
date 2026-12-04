import Foundation
import Testing

@testable import CrewdeckKit

private struct Sample: Codable, Sendable, Equatable {
    var name: String
    var bytes: Int
}

private func scratch() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-cache-\(UUID().uuidString)")
}

private func permissions(_ url: URL) -> Int {
    ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

@Suite struct ResultCacheTests {
    @Test func roundTripKeepsValueDateAndPath() throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResultCache(directory: dir, coreVersion: "core-1", now: { Date().addingTimeInterval(-60) })
        cache.store(Sample(name: "a", bytes: 7), screen: .cartografo, path: "/Users/x", params: "analyze")
        let loaded = try #require(cache.load(Sample.self, screen: .cartografo, path: "/Users/x"))
        #expect(loaded.value == Sample(name: "a", bytes: 7))
        #expect(abs(loaded.savedAt.timeIntervalSinceNow + 60) < 5)
        #expect(loaded.path == "/Users/x" && loaded.params == "analyze")
        // Otra ruta o pantalla no se mezclan.
        #expect(cache.load(Sample.self, screen: .cartografo, path: "/Users/y") == nil)
        #expect(cache.load(Sample.self, screen: .mayordomo) == nil)
    }

    @Test func fileIsJsonWithSchemaCoreVersionAndOwnerOnlyPermissions() throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResultCache(directory: dir, coreVersion: "core-1")
        cache.store(Sample(name: "a", bytes: 1), screen: .mayordomo)
        let file = dir.appendingPathComponent("mayordomo.json")
        let json = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(json["schemaVersion"] as? Int == ResultCache.schemaVersion)
        #expect(json["coreVersion"] as? String == "core-1")
        #expect(json["savedAt"] is String && json["params"] is String && json["payload"] != nil)
        #expect(permissions(file) == 0o600)
        #expect(permissions(dir) == 0o700)
        // Sin temporales sueltos tras escribir.
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names == ["mayordomo.json"])
    }

    @Test func aDifferentCoreInvalidatesTheCache() {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        ResultCache(directory: dir, coreVersion: "core-1").store(Sample(name: "a", bytes: 1), screen: .home)
        let other = ResultCache(directory: dir, coreVersion: "core-2")
        #expect(other.load(Sample.self, screen: .home) == nil)
        // Y queda borrada: el core viejo ya no la puede leer.
        #expect(ResultCache(directory: dir, coreVersion: "core-1").load(Sample.self, screen: .home) == nil)
    }

    @Test func aDifferentSchemaInvalidatesTheCache() throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResultCache(directory: dir, coreVersion: "core-1")
        cache.store(Sample(name: "a", bytes: 1), screen: .medico)
        let file = dir.appendingPathComponent("medico.json")
        let text = try String(contentsOf: file, encoding: .utf8)
        try text.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":99")
            .write(to: file, atomically: true, encoding: .utf8)
        #expect(cache.load(Sample.self, screen: .medico) == nil)
    }

    @Test func aCorruptFileIsIgnoredAndRemoved() throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResultCache(directory: dir, coreVersion: "core-1")
        cache.store(Sample(name: "a", bytes: 1), screen: .mayordomo)
        let file = dir.appendingPathComponent("mayordomo.json")
        try Data("{ esto no es json".utf8).write(to: file)
        #expect(cache.load(Sample.self, screen: .mayordomo) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // Un payload de otra forma (esquema viejo del modelo) también se descarta sin fallar.
        cache.store(Sample(name: "a", bytes: 1), screen: .mayordomo)
        #expect(cache.load([Int].self, screen: .mayordomo) == nil)
        // Y se puede volver a guardar.
        cache.store(Sample(name: "b", bytes: 2), screen: .mayordomo)
        #expect(cache.load(Sample.self, screen: .mayordomo)?.value.name == "b")
    }

    @Test func staleResultsAreStillReadableButFlaggedByTheTTL() {
        let suite = "crewdeck.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let ttl = CacheTTL(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // Cartógrafo y Mayordomo: 24 h por defecto.
        #expect(ttl.hours(.cartografo) == 24 && ttl.hours(.mayordomo) == 24)
        #expect(!ttl.isStale(now.addingTimeInterval(-23 * 3600), screen: .cartografo, now: now))
        #expect(ttl.isStale(now.addingTimeInterval(-25 * 3600), screen: .cartografo, now: now))
        // Médico e Inicio no caducan: se releen al abrir.
        #expect(ttl.hours(.medico) == nil && ttl.hours(.home) == nil)
        #expect(!ttl.isStale(.distantPast, screen: .medico, now: now))
        // Configurable por pantalla.
        defaults.set(48, forKey: CacheTTL.key(.cartografo))
        #expect(ttl.hours(.cartografo) == 48)
        #expect(!ttl.isStale(now.addingTimeInterval(-30 * 3600), screen: .cartografo, now: now))
        #expect(ttl.hours(.mayordomo) == 24)
    }

    @Test func oldFilesAreCleanedUpOnWrite() throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResultCache(directory: dir, coreVersion: "core-1", maxAge: 3600)
        cache.store(Sample(name: "viejo", bytes: 1), screen: .barrendero)
        let old = dir.appendingPathComponent("barrendero.json")
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: old.path)
        cache.store(Sample(name: "nuevo", bytes: 1), screen: .mecanico)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(cache.load(Sample.self, screen: .mecanico) != nil)
    }

    @Test func sizeLimitDropsTheOldestFirst() throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResultCache(directory: dir, coreVersion: "core-1", maxBytes: 900)
        let blob = String(repeating: "x", count: 400)
        cache.store(Sample(name: blob, bytes: 1), screen: .home)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-300)],
            ofItemAtPath: dir.appendingPathComponent("home.json").path)
        cache.store(Sample(name: blob, bytes: 2), screen: .medico)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-200)],
            ofItemAtPath: dir.appendingPathComponent("medico.json").path)
        cache.store(Sample(name: blob, bytes: 3), screen: .mayordomo)
        #expect(cache.totalBytes <= 900)
        #expect(cache.load(Sample.self, screen: .home) == nil)
        #expect(cache.load(Sample.self, screen: .mayordomo) != nil)
    }

    @Test func clearRemovesEverything() {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResultCache(directory: dir, coreVersion: "core-1")
        cache.store(Sample(name: "a", bytes: 1), screen: .home)
        cache.store(Sample(name: "b", bytes: 1), screen: .cartografo, path: "/x")
        #expect(cache.clear() == 2)
        #expect(cache.totalBytes == 0 && cache.load(Sample.self, screen: .home) == nil)
        #expect(cache.clear() == 0)
    }

    @Test func concurrentWritersAndReadersNeverSeeATornFile() async {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Dos instancias sobre la misma carpeta (dos procesos o dos modelos): el `rename` atómico basta.
        let a = ResultCache(directory: dir, coreVersion: "core-1")
        let b = ResultCache(directory: dir, coreVersion: "core-1")
        let torn = Counter()
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<40 {
                group.addTask {
                    let writer = i % 2 == 0 ? a : b
                    writer.store(Sample(name: String(repeating: "z", count: 2000 + i), bytes: i), screen: .cartografo, path: "/p")
                }
                group.addTask {
                    // Un valor leído a medias sería nil Y borraría el fichero; nil solo es válido si aún no hay nada.
                    let reader = i % 2 == 0 ? b : a
                    if let got = reader.load(Sample.self, screen: .cartografo, path: "/p"),
                        got.value.name.count != 2000 + got.value.bytes
                    {
                        torn.add()
                    }
                }
            }
        }
        #expect(torn.value == 0)
        let last = a.load(Sample.self, screen: .cartografo, path: "/p")
        #expect(last != nil && last!.value.name.count == 2000 + last!.value.bytes)
    }

    @Test func fingerprintChangesWithTheBinary() throws {
        let dir = scratch()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bin = dir.appendingPathComponent("crewdeck")
        try Data("a".utf8).write(to: bin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        let locator = Locator(environment: [:], explicitBinary: bin.path, bundleHelper: nil, home: dir)
        let first = ResultCache.fingerprint(of: locator)
        try Data("bb".utf8).write(to: bin)
        #expect(ResultCache.fingerprint(of: locator) != first)
        let missing = Locator(environment: [:], explicitBinary: dir.appendingPathComponent("nada").path, bundleHelper: nil, home: dir)
        #expect(ResultCache.fingerprint(of: missing) == "desconocido")
    }

    @Test func agoTextIsSpanishAndSingularAware() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(Ago.text(from: now.addingTimeInterval(-5), now: now) == "hace unos segundos")
        #expect(Ago.text(from: now.addingTimeInterval(-60), now: now) == "hace 1 minuto")
        #expect(Ago.text(from: now.addingTimeInterval(-26 * 60), now: now) == "hace 26 minutos")
        #expect(Ago.text(from: now.addingTimeInterval(-3 * 3600), now: now) == "hace 3 horas")
        #expect(Ago.text(from: now.addingTimeInterval(-86_400), now: now) == "hace 1 día")
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
