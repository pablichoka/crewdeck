import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

/// Un «Mole» que lee el disco de verdad (lista los hijos con su tamaño). `stale` devuelve lo guardado en lugar de leer:
/// así se reproduce la caché rancia de Mole (el total de un ancestro que no vio cambiar su fecha).
final class DiskRunner: CrewdeckRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var staleData: [String: Analyze] = [:]

    var calls: [String] { lock.withLock { log } }
    func serveStale(_ path: String, _ data: Analyze) { lock.withLock { staleData[path] = data } }
    func stopServingStale() { lock.withLock { staleData = [:] } }

    static func size(of url: URL) -> Int {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0 }
        return ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).reduce(0) { $0 + size(of: url.appendingPathComponent($1)) }
    }

    static func scan(_ path: String) -> Analyze {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: path)) ?? []
        let entries = names.map { name -> Entry in
            let url = URL(fileURLWithPath: path).appendingPathComponent(name)
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            return Entry(
                name: name, path: url.path, sizeBytes: size(of: url), isDir: isDir.boolValue, scanStatus: .complete,
                kind: Kind(category: isDir.boolValue ? "folder" : "other", label: nil, extension: nil))
        }.sorted { $0.sizeBytes > $1.sizeBytes }
        return Analyze(
            path: path, overview: false, scanStatus: .complete, totalBytes: entries.reduce(0) { $0 + $1.sizeBytes },
            totalFiles: entries.count, entries: entries, largeFiles: [], unread: [])
    }

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        guard case .analyze(let path?) = command else { throw BridgeError.launchFailed("solo analyze") }
        lock.withLock { log.append(path) }
        let data = lock.withLock { staleData[path] } ?? Self.scan(path)
        guard let value = data as? T else { throw BridgeError.launchFailed("tipo") }
        return Outcome(data: value, exitCode: 0)
    }

    func cancel(_ command: Command) async {}
}

/// Mueve «a la Papelera» borrando dentro de la carpeta de scratch de la prueba (nunca toca la Papelera real).
struct ScratchTrasher: Trasher {
    func trash(_ url: URL) throws {
        guard (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil else { throw TrashAlreadyGone(path: url.path) }
        try FileManager.default.removeItem(at: url)
    }
}

struct F3Scratch {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-f3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    @discardableResult
    func make(_ relative: String, bytes: Int = 0) throws -> URL {
        let url = root.appendingPathComponent(relative)
        if bytes > 0 {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: url)
        } else {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

/// Flujo completo del Cartógrafo al mover a la Papelera (F3), con carpetas de scratch.
@Suite(.serialized) @MainActor struct F3TrashFlowTests {
    private func model(_ scratch: F3Scratch, runner: DiskRunner, trasher: any Trasher) -> (CartografoModel, ResultCache) {
        let cache = ResultCache(directory: scratch.root.appendingPathComponent("_cache"), coreVersion: "core-f3")
        let model = CartografoModel(runner: runner)
        model.cache = cache
        model.homeDirectory = scratch.root.path
        model.trash.home = scratch.root.path
        model.trash.trasher = trasher
        model.pathExists = { FileManager.default.fileExists(atPath: $0) }
        return (model, cache)
    }

    private func paths(_ model: CartografoModel) -> [String] { model.current?.data.entries.map(\.path) ?? [] }

    /// Lo que hace el usuario: analizar → marcar → hoja → confirmar → fila fuera y totales nuevos → Actualizar →
    /// sigue fuera → mover algo que ya no existe → sin error.
    private func fullFlow(trasher: any Trasher, scratch: F3Scratch) async throws {
        let keep = try scratch.make("A/keep/k.bin", bytes: 1000)
        let probe = try scratch.make("A/crewdeck-f3-probe-\(UUID().uuidString)/p.bin", bytes: 5000).deletingLastPathComponent()
        let a = scratch.root.appendingPathComponent("A").path
        let runner = DiskRunner()
        let (model, cache) = model(scratch, runner: runner, trasher: trasher)
        model.trash.noticeLifetime = .seconds(30)

        await model.open(a)
        #expect(model.current?.data.totalBytes == 6000 && paths(model).count == 2)

        model.toggle(probe.path)
        model.requestTrash()
        #expect(model.trash.pending?.items.map(\.path) == [probe.path])  // la hoja se abre; aún no se movió nada
        #expect(FileManager.default.fileExists(atPath: probe.path))

        await model.confirmTrash()
        #expect(!FileManager.default.fileExists(atPath: probe.path))
        #expect(paths(model) == [keep.deletingLastPathComponent().path])  // la fila desapareció
        #expect(model.current?.data.totalBytes == 1000)  // total nuevo
        #expect(model.selection.isEmpty)
        #expect(model.trash.notice?.severity == .info && model.error == nil)
        let stored = cache.load(Analyze.self, screen: .cartografo, path: a)?.value
        #expect(stored?.entries.map(\.path) == [keep.deletingLastPathComponent().path] && stored?.totalBytes == 1000)  // caché en disco al día
        #expect(runner.calls == [a, a])  // análisis inicial + reanálisis en segundo plano (sin pantalla de carga)
        #expect(!model.isRefreshing && model.phase == .loaded)

        await model.refresh()  // «Actualizar»
        #expect(paths(model) == [keep.deletingLastPathComponent().path] && model.current?.data.totalBytes == 1000)
        #expect(model.trash.notice == nil)  // el aviso era de la pantalla anterior

        // Mover algo que ya no existe: no es un fallo.
        model.trash.request(items: [(probe.path, 5000)], root: a)
        await model.confirmTrash()
        #expect(model.trash.failures.isEmpty && model.trash.gone == [probe.path] && model.error == nil)
        #expect(model.trash.notice?.severity == .info)
        #expect(model.trash.notice?.message.contains("ya no estaba") == true)
        #expect(paths(model) == [keep.deletingLastPathComponent().path])
    }

    @Test func fullFlowWithScratchTrasher() async throws {
        let scratch = try F3Scratch()
        defer { scratch.cleanup() }
        try await fullFlow(trasher: ScratchTrasher(), scratch: scratch)
    }

    /// `FileManagerTrasher` de verdad: deja un par de ficheros en la Papelera REAL del usuario, así que solo corre si
    /// se pide (`CREWDECK_REAL_TRASH=1`); el nombre `crewdeck-f3-probe-<uuid>` los identifica.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CREWDECK_REAL_TRASH"] == "1"))
    func fullFlowWithRealFileManagerTrasher() async throws {
        let scratch = try F3Scratch()
        defer { scratch.cleanup() }
        try await fullFlow(trasher: FileManagerTrasher(), scratch: scratch)
    }

    /// Caso reproducido con el `crewdeck` real: Mole da por buena la entrada de un ancestro (su carpeta no cambió) y
    /// devuelve la carpeta ya movida. La pantalla no la enseña, aunque el reanálisis llegue rancio.
    @Test func staleMoleResultNeverShowsAFolderThatNoLongerExists() async throws {
        let scratch = try F3Scratch()
        defer { scratch.cleanup() }
        try scratch.make("A/B/C/keep/k.bin", bytes: 2000)
        let random = try scratch.make("A/B/C/random/big.bin", bytes: 9000).deletingLastPathComponent()
        let b = scratch.root.appendingPathComponent("A/B").path
        let c = scratch.root.appendingPathComponent("A/B/C").path
        let runner = DiskRunner()
        let (model, _) = model(scratch, runner: runner, trasher: ScratchTrasher())

        await model.open(c)
        let before = DiskRunner.scan(c)
        let beforeB = DiskRunner.scan(b)
        model.toggle(random.path)
        model.requestTrash()
        await model.confirmTrash()
        // Mole sigue sirviendo lo de antes para C (caché rancia): la lista no puede recuperar «random».
        runner.serveStale(c, before)
        await model.refresh()
        #expect(!paths(model).contains(random.path))
        #expect(model.current?.data.totalBytes == 2000)
        // Lo mismo si se llega desde un ancestro con su total rancio.
        runner.serveStale(b, beforeB)
        await model.open(b, force: true)
        #expect(model.current?.data.entries.map(\.path) == [c])
        #expect(model.current?.data.entries.first?.sizeBytes == 11000)  // el total del ancestro es rancio: lo sabemos y por eso se invalida la caché de Mole
    }

    /// Tras mover algo, se descartan de memoria y de la caché en disco los análisis de los ancestros (su total cambió)
    /// y los de dentro de lo movido; el de la carpeta actual queda guardado ya al día; y de la caché de Mole se borran
    /// solo las entradas de la cadena, nada más.
    @Test func ancestorsAndMoleCacheAreInvalidatedButOtherThingsKept() async throws {
        let scratch = try F3Scratch()
        defer { scratch.cleanup() }
        try scratch.make("A/B/C/keep/k.bin", bytes: 2000)
        let random = try scratch.make("A/B/C/random/big.bin", bytes: 9000).deletingLastPathComponent()
        let a = scratch.root.appendingPathComponent("A").path
        let b = scratch.root.appendingPathComponent("A/B").path
        let c = scratch.root.appendingPathComponent("A/B/C").path
        let (model, cache) = model(scratch, runner: DiskRunner(), trasher: ScratchTrasher())
        let moleDir = scratch.root.appendingPathComponent("_mole", isDirectory: true)
        try FileManager.default.createDirectory(at: moleDir, withIntermediateDirectories: true)
        let mole = MoleAnalyzerCache(directory: moleDir)
        model.moleCache = mole
        let unrelated = mole.fileURL(for: scratch.root.appendingPathComponent("otra").path)
        for path in [a, b, c, random.path] { try Data("x".utf8).write(to: mole.fileURL(for: path)) }
        try Data("x".utf8).write(to: unrelated)

        await model.open(a)
        await model.open(b)
        await model.open(c)
        await model.open(random.path)
        await model.open(c)
        #expect(cache.load(Analyze.self, screen: .cartografo, path: a) != nil)
        model.toggle(random.path)
        model.requestTrash()
        await model.confirmTrash()

        #expect(model.analyses[a] == nil && model.analyses[b] == nil && model.analyses[random.path] == nil)
        #expect(cache.load(Analyze.self, screen: .cartografo, path: a) == nil)
        #expect(cache.load(Analyze.self, screen: .cartografo, path: b) == nil)
        #expect(cache.load(Analyze.self, screen: .cartografo, path: random.path) == nil)
        #expect(cache.load(Analyze.self, screen: .cartografo, path: c)?.value.totalBytes == 2000)
        for path in [a, b, c, random.path] { #expect(!FileManager.default.fileExists(atPath: mole.fileURL(for: path).path)) }
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        // Entrar de nuevo en un ancestro reanaliza (ya no hay resultado viejo) y trae el total real.
        await model.goUp()
        #expect(model.currentPath == b && model.current?.data.totalBytes == 2000)
    }

    @Test func staleTrashNoticeIsClearedOnFolderChangeAndOnRefresh() async throws {
        let scratch = try F3Scratch()
        defer { scratch.cleanup() }
        try scratch.make("A/x/f.bin", bytes: 10)
        try scratch.make("B/y/f.bin", bytes: 10)
        let a = scratch.root.appendingPathComponent("A").path
        let b = scratch.root.appendingPathComponent("B").path
        let (model, _) = model(scratch, runner: DiskRunner(), trasher: ScratchTrasher())
        model.trash.noticeLifetime = .seconds(60)
        await model.open(a)
        model.toggle(scratch.root.appendingPathComponent("A/x").path)
        model.requestTrash()
        await model.confirmTrash()
        #expect(model.trash.notice != nil)
        await model.open(b)  // cambiar de carpeta
        #expect(model.trash.notice == nil)
        model.trash.request(items: [(scratch.root.appendingPathComponent("B/y").path, 10)], root: b)
        await model.confirmTrash()
        #expect(model.trash.notice != nil)
        await model.refresh()  // reanalizar
        #expect(model.trash.notice == nil)
    }
}
