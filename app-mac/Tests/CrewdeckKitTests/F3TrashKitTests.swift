import Foundation
import Testing

@testable import CrewdeckKit

@Suite struct MoleAnalyzerCacheTests {
    @Test func xxHash64MatchesTheReferenceVectors() {
        #expect(MoleAnalyzerCache.xxh64([]) == 0xEF46_DB37_51D8_E999)
        #expect(MoleAnalyzerCache.xxh64(Array("abc".utf8)) == 0x44BC_2CF5_AD77_0999)
        // Más de 32 bytes (rama de 4 acumuladores): mismo resultado que la referencia de xxhash.
        #expect(MoleAnalyzerCache.xxh64(Array("Nobody inspects the spammish repetition".utf8)) == 0xFBCE_A83C_8A37_8BF1)
    }

    /// Nombre que Mole 1.75 dio de verdad a la entrada de esta ruta en `~/.cache/mole/analyzer` (comprobado con el
    /// `crewdeck` real): si Mole cambia el formato, esta prueba avisa en vez de dejar de invalidar en silencio.
    @Test func fileNameMatchesWhatRealMoleWrote() {
        let cache = MoleAnalyzerCache(directory: URL(fileURLWithPath: "/x"))
        let path = "/var/folders/gt/j80lq7l95h351mvq46xh9cd00000gn/T/f3deep/A/B/C"
        #expect(cache.fileURL(for: path).lastPathComponent == "df91eef16a90f5ae.cache")
        #expect(cache.fileURL(for: "/var/folders/gt/j80lq7l95h351mvq46xh9cd00000gn/T/f3deep/A/B").lastPathComponent == "3ddcd6a18dd00687.cache")
    }

    @Test func chainListsThePathAndEveryAncestor() {
        #expect(MoleAnalyzerCache.chain(of: "/a/b/c") == ["/a/b/c", "/a/b", "/a", "/"])
        #expect(MoleAnalyzerCache.chain(of: "/a/b/../c/") == ["/a/c", "/a", "/"])
    }

    @Test func invalidatingRemovesOnlyTheChain() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-mole-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = MoleAnalyzerCache(directory: dir)
        let chain = ["/h/A/B/C/random", "/h/A/B/C", "/h/A/B", "/h/A"]
        for path in chain + ["/h/A/otra", "/h/Z"] { try Data("x".utf8).write(to: cache.fileURL(for: path)) }
        #expect(cache.invalidateAncestry(of: ["/h/A/B/C/random"]) == 4)
        for path in chain { #expect(!FileManager.default.fileExists(atPath: cache.fileURL(for: path).path)) }
        #expect(FileManager.default.fileExists(atPath: cache.fileURL(for: "/h/A/otra").path))
        #expect(FileManager.default.fileExists(atPath: cache.fileURL(for: "/h/Z").path))
        #expect(cache.invalidateAncestry(of: ["/h/A/B/C/random"]) == 0)  // sin nada que borrar no falla
    }
}

@Suite struct AnalyzeRemovingTests {
    private let folder = Kind(category: "folder", label: nil, extension: nil)

    private func entry(_ path: String, _ size: Int, dir: Bool = true) -> Entry {
        Entry(name: (path as NSString).lastPathComponent, path: path, sizeBytes: size, isDir: dir, scanStatus: .complete, kind: folder)
    }

    private func sample() -> Analyze {
        Analyze(
            path: "/h", overview: false, scanStatus: .complete, totalBytes: 100, totalFiles: 10,
            entries: [entry("/h/a", 60), entry("/h/b", 30), entry("/h/f.txt", 10, dir: false)],
            largeFiles: [
                LargeFile(name: "x", path: "/h/a/x", sizeBytes: 40, kind: folder),
                LargeFile(name: "y", path: "/h/b/y", sizeBytes: 20, kind: folder)
            ])
    }

    @Test func removingAnEntryDropsItsRowTotalAndLargeFilesInsideIt() {
        let result = sample().removing(["/h/a"])
        #expect(result.entries.map(\.path) == ["/h/b", "/h/f.txt"])
        #expect(result.totalBytes == 40)
        #expect(result.largeFiles?.map(\.path) == ["/h/b/y"])
        #expect(result.totalFiles == 10)  // el nº de ficheros de una carpeta se sabe al reanalizar
        #expect(sample().removing(["/h/f.txt"]).totalFiles == 9)
        #expect(sample().removing(["/h/ab"]) == sample())  // prefijo de nombre no es «dentro»
    }

    @Test func anEntryContainingTheRemovedOneShrinksByItsSize() {
        let result = sample().removing(["/h/a/deep"], sizes: ["/h/a/deep": 25])
        #expect(result.entries.first?.sizeBytes == 35 && result.totalBytes == 75)
    }

    @Test func removingMissingUsesTheDisk() {
        let result = sample().removingMissing { $0 != "/h/b" }
        #expect(result.entries.map(\.path) == ["/h/a", "/h/f.txt"] && result.totalBytes == 70)
        #expect(sample().removingMissing { _ in true } == sample())
    }
}
