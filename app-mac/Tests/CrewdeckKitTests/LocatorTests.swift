import CrewdeckKit
import Foundation
import Testing

@Suite struct LocatorTests {
    /// Crea un `crewdeck` ejecutable en `dir/relative`.
    static func tool(_ dir: URL, _ relative: String) throws -> URL {
        let url = dir.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    static func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-loc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func crewdeckBinWins() throws {
        let dir = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dev = try Self.tool(dir, "dev/crewdeck")
        let bundle = try Self.tool(dir, "App.app/Contents/Helpers/crewdeck")
        _ = try Self.tool(dir, "home/.local/bin/crewdeck")
        let locator = Locator(
            environment: ["CREWDECK_BIN": dev.path], bundleHelper: bundle, home: dir.appendingPathComponent("home"))
        #expect(try locator.locate() == dev)
    }

    @Test func explicitBinaryBeatsEnvironmentAndBundle() throws {
        let dir = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let explicit = try Self.tool(dir, "smoke/crewdeck")
        let dev = try Self.tool(dir, "dev/crewdeck")
        let bundle = try Self.tool(dir, "App.app/Contents/Helpers/crewdeck")
        let locator = Locator(
            environment: ["CREWDECK_BIN": dev.path], explicitBinary: explicit.path, bundleHelper: bundle,
            home: dir.appendingPathComponent("home"))
        #expect(try locator.locate() == explicit)
    }

    @Test func bundleBeforeLocalBin() throws {
        let dir = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let bundle = try Self.tool(dir, "App.app/Contents/Helpers/crewdeck")
        _ = try Self.tool(dir, "home/.local/bin/crewdeck")
        let locator = Locator(environment: [:], bundleHelper: bundle, home: dir.appendingPathComponent("home"))
        #expect(try locator.locate() == bundle)
    }

    @Test func fallsBackToLocalBin() throws {
        let dir = try Self.scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let local = try Self.tool(dir, "home/.local/bin/crewdeck")
        let locator = Locator(
            environment: ["CREWDECK_BIN": "/no/existe"], bundleHelper: dir.appendingPathComponent("falta"),
            home: dir.appendingPathComponent("home"))
        #expect(try locator.locate() == local)
    }

    @Test func nothingFoundListsEveryCandidate() {
        let locator = Locator(
            environment: ["CREWDECK_BIN": "/a/crewdeck"], bundleHelper: URL(fileURLWithPath: "/b/crewdeck"),
            home: URL(fileURLWithPath: "/h"))
        #expect(throws: BridgeError.binaryNotFound(searched: ["/a/crewdeck", "/b/crewdeck", "/h/.local/bin/crewdeck"])) {
            try locator.locate()
        }
    }
}
