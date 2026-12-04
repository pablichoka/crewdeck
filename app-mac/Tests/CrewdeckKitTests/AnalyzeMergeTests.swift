import Foundation
import Testing

@testable import CrewdeckKit

private let kind = Kind(category: "folder", label: nil, extension: nil)

private func entry(_ path: String, _ size: Int, _ status: ScanStatus = .complete) -> Entry {
    Entry(
        name: (path as NSString).lastPathComponent, path: path, sizeBytes: size, isDir: true, scanStatus: status,
        kind: kind)
}

private func analysis(
    _ path: String, total: Int, files: Int? = 10, entries: [Entry], unread: [Unread] = [], status: ScanStatus = .partial,
    large: [LargeFile]? = []
) -> Analyze {
    Analyze(
        path: path, overview: false, scanStatus: status, totalBytes: total, totalFiles: files, entries: entries,
        largeFiles: large, unread: unread)
}

@Suite struct AnalyzeMergeTests {
    private let library = "/Users/u/Library"
    private let base: Analyze

    init() {
        base = analysis(
            "/Users/u", total: 1000, files: 10,
            entries: [entry("/Users/u/Library", 600, .partial), entry("/Users/u/Docs", 400)],
            unread: [
                Unread(path: "/Users/u/Library/Mail", reason: .permission),
                Unread(path: "/Users/u/Library/Messages", reason: .permission),
                Unread(path: "/Users/u/Library/Gone", reason: .missing),
            ])
    }

    @Test func onlyPermissionAndErrorFoldersAreRetryable() {
        #expect(base.retryableUnread.map(\.path) == ["/Users/u/Library/Mail", "/Users/u/Library/Messages"])
    }

    @Test func mergingAddsTheRetriedFoldersWithoutTouchingTheRest() {
        let mail = analysis(
            "/Users/u/Library/Mail", total: 300, files: 4, entries: [], status: .complete,
            large: [LargeFile(name: "a.mbox", path: "/Users/u/Library/Mail/a.mbox", sizeBytes: 250, kind: kind)])
        let messages = analysis("/Users/u/Library/Messages", total: 50, files: 2, entries: [], status: .complete)
        let merged = base.merging(retried: [mail.path: mail, messages.path: messages])
        #expect(merged.totalBytes == 1350 && merged.totalFiles == 16)
        let lib = merged.entries.first { $0.path == library }
        #expect(lib?.sizeBytes == 950)
        #expect(merged.entries.first { $0.path == "/Users/u/Docs" }?.sizeBytes == 400)
        // Los datos reordenan por tamaño y el resto no se vuelve a pedir.
        #expect(merged.entries.map(\.path) == [library, "/Users/u/Docs"])
        #expect(merged.largeFiles?.map(\.name) == ["a.mbox"])
        // Solo queda lo que no se puede arreglar (no existe): el análisis cuenta como completo en lo recuperable.
        #expect(merged.unread.map(\.path) == ["/Users/u/Library/Gone"])
        #expect(lib?.scanStatus == .partial)
    }

    @Test func aRetryThatStillFailsKeepsTheFolderListed() {
        let mail = analysis("/Users/u/Library/Mail", total: 300, entries: [], status: .complete)
        let merged = base.merging(retried: [mail.path: mail])
        #expect(merged.totalBytes == 1300)
        #expect(merged.unread.map(\.path).contains("/Users/u/Library/Messages"))
        #expect(!merged.unread.map(\.path).contains("/Users/u/Library/Mail"))
        #expect(merged.scanStatus == .partial)
    }

    @Test func completeOnceNothingRecoverableIsLeft() {
        let plain = analysis(
            "/Users/u", total: 1000, entries: [entry("/Users/u/Library", 600, .partial)],
            unread: [Unread(path: "/Users/u/Library/Mail", reason: .permission)])
        let mail = analysis("/Users/u/Library/Mail", total: 300, entries: [], status: .complete)
        let merged = plain.merging(retried: [mail.path: mail])
        #expect(merged.scanStatus == .complete && merged.unread.isEmpty)
        #expect(merged.entries[0].scanStatus == .complete && merged.entries[0].sizeBytes == 900)
    }

    @Test func nestedUnreadFoldersFromTheRetryReplaceTheOldOne() {
        let mail = analysis(
            "/Users/u/Library/Mail", total: 100, entries: [],
            unread: [Unread(path: "/Users/u/Library/Mail/V10", reason: .permission)])
        let merged = base.merging(retried: [mail.path: mail])
        #expect(merged.unread.map(\.path).contains("/Users/u/Library/Mail/V10"))
        #expect(!merged.unread.map(\.path).contains("/Users/u/Library/Mail"))
    }

    @Test func nothingRetriedChangesNothingAndOldCoresDecodeWithoutUnread() throws {
        #expect(base.merging(retried: [:]) == base)
        let json = """
            {"path":"/","overview":false,"scan_status":"complete","total_bytes":1,"total_files":1,"entries":[],"large_files":[]}
            """
        let decoded = try Contract.decoder.decode(Analyze.self, from: Data(json.utf8))
        #expect(decoded.unread.isEmpty)
        let withUnread = """
            {"path":"/","overview":false,"scan_status":"partial","total_bytes":1,"total_files":1,"entries":[],"large_files":[],
            "unread":[{"path":"/x","reason":"other_user","detail":null}]}
            """
        #expect(try Contract.decoder.decode(Analyze.self, from: Data(withUnread.utf8)).unread.first?.reason == .otherUser)
    }
}
