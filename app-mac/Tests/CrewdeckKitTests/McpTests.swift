import Foundation
import Testing

@testable import CrewdeckKit

/// Carpeta temporal propia de cada prueba.
private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-mcp-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct McpSnippetsTests {
    @Test func blocksCarryTheAbsolutePath() {
        let path = "/Users/ana/.local/bin/crewdeck"
        #expect(McpSnippets.claudeCode(binary: path) == "claude mcp add crewdeck -- /Users/ana/.local/bin/crewdeck mcp")
        let desktop = McpSnippets.claudeDesktop(binary: path)
        #expect(desktop.contains(#""command": "/Users/ana/.local/bin/crewdeck""#) && desktop.contains(#""args": ["mcp"]"#))
        let hermes = McpSnippets.hermes(binary: path)
        #expect(hermes.hasPrefix("mcp_servers:\n  crewdeck:\n") && hermes.contains(#"command: "/Users/ana/.local/bin/crewdeck""#))
    }

    @Test func desktopBlockIsValidJSONAndPathsWithSpacesAreQuoted() throws {
        let path = "/Applications/My Apps/Crew's deck.app/Contents/Helpers/crewdeck"
        let object = try JSONSerialization.jsonObject(with: Data(McpSnippets.claudeDesktop(binary: path).utf8)) as? [String: Any]
        let server = ((object?["mcpServers"] as? [String: Any])?["crewdeck"]) as? [String: Any]
        #expect(server?["command"] as? String == path && server?["args"] as? [String] == ["mcp"])
        #expect(McpSnippets.claudeCode(binary: path)
            == "claude mcp add crewdeck -- '/Applications/My Apps/Crew'\\''s deck.app/Contents/Helpers/crewdeck' mcp")
    }
}

@Suite struct McpConfigFileTests {
    private let secret = "token = \"ghp_NOT_A_REAL_TOKEN\"\n"

    @Test func missingFileOrKeyMeansDisabled() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = McpConfigFile(url: dir.appendingPathComponent("config.toml"))
        #expect(try file.allowApply() == false)
        try "profile = \"cli\"\n[mcp]\nmax_items = 5\n".write(to: file.url, atomically: true, encoding: .utf8)
        #expect(try file.allowApply() == false)
    }

    @Test func enablingCreatesTheFileWithPrivatePermissionsAndTogglesBack() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = McpConfigFile(url: dir.appendingPathComponent("nuevo/config.toml"))
        try file.setAllowApply(true)
        #expect(try String(contentsOf: file.url, encoding: .utf8) == "[mcp]\nallow_apply = true\n")
        #expect(try file.allowApply())
        let mode = try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
        try file.setAllowApply(false)
        #expect(try file.allowApply() == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.url.deletingLastPathComponent().path) == ["config.toml"])
    }

    @Test func keepsTokensCommentsAndEverythingElseByteForByte() throws {
        let original = "# mi config\nprofile = \"cli\"\n\(secret)\n[mole]\npath = \"/x\"\n\n[mcp]\n# permitir\nallow_apply = false   # no tocar\nmax_items = 50\n\n[otra]\nk = 1\n"
        let updated = try McpConfigFile.setting(allowApply: true, in: original)
        #expect(updated == original.replacingOccurrences(of: "allow_apply = false   # no tocar", with: "allow_apply = true   # no tocar"))
        #expect(updated.contains(secret))
        #expect(McpConfigFile.allowApply(in: updated))
    }

    @Test func insertsInsideAnExistingSectionOrAppendsOne() throws {
        let inside = try McpConfigFile.setting(allowApply: true, in: "[mcp]\nmax_items = 5\n\n[otra]\nk = 1\n")
        #expect(inside == "[mcp]\nmax_items = 5\nallow_apply = true\n\n[otra]\nk = 1\n")
        let empty = try McpConfigFile.setting(allowApply: true, in: "[mcp]\n[otra]\nk = 1\n")
        #expect(empty == "[mcp]\nallow_apply = true\n[otra]\nk = 1\n")
        let appended = try McpConfigFile.setting(allowApply: true, in: "profile = \"cli\"")
        #expect(appended == "profile = \"cli\"\n\n[mcp]\nallow_apply = true\n")
    }

    @Test func ignoresLookalikesAndRefusesLayoutsItCannotEditSafely() throws {
        // `[mcp]` y `allow_apply` dentro de una cadena multilínea o de otra tabla no cuentan.
        let tricky = "note = \"\"\"\n[mcp]\nallow_apply = true\n\"\"\"\n[otra]\nallow_apply = true\n"
        #expect(McpConfigFile.allowApply(in: tricky) == false)
        #expect(try McpConfigFile.setting(allowApply: true, in: tricky).hasSuffix("\n[mcp]\nallow_apply = true\n"))
        for layout in ["mcp.allow_apply = true\n", "mcp = { allow_apply = true }\n", "[mcp.sub]\nx = 1\n"] {
            #expect(throws: McpConfigError.unsupportedLayout) { try McpConfigFile.setting(allowApply: true, in: layout) }
        }
    }

    @Test func keepsWindowsLineEndings() throws {
        let updated = try McpConfigFile.setting(allowApply: true, in: "[mcp]\r\nmax_items = 5\r\n")
        #expect(updated == "[mcp]\r\nmax_items = 5\r\nallow_apply = true\r\n")
        #expect(McpConfigFile.allowApply(in: updated))
    }

    @Test func writesThroughASymlinkWithoutReplacingIt() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = dir.appendingPathComponent("dotfiles/config.toml")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "profile = \"cli\"\n".write(to: real, atomically: true, encoding: .utf8)
        let link = dir.appendingPathComponent("config.toml")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try McpConfigFile(url: link).setAllowApply(true)
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == real.path)
        #expect(try String(contentsOf: real, encoding: .utf8) == "profile = \"cli\"\n\n[mcp]\nallow_apply = true\n")
    }
}

@Suite struct McpAuditLogTests {
    private let lines = [
        #"{"ts":1796325000,"pid":10,"event":"rejected","tool":"crewdeck_clean_apply","preview_id":"pv_x","detail":{"reason":"confirm incorrecto"}}"#,
        "esto no es json",
        #"{"ts":1796325100,"pid":10,"event":"started","tool":"crewdeck_clean_apply","preview_id":"pv_y","detail":{}}"#,
        #"{"ts":1796325200,"pid":10,"event":"finished","tool":"crewdeck_clean_apply","preview_id":"pv_y","detail":{"outcome":"ok","items":9,"done":7,"skipped":2,"failed":0}}"#,
    ]

    @Test func readsTheLastEntriesNewestFirstAndSkipsGarbage() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("mcp-audit.log")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        let all = McpAuditLog(url: url).recent(limit: 10)
        #expect(all.map(\.event) == ["finished", "started", "rejected"])
        #expect(all[0].summary == "ok · elementos 9 · hechos 7 · omitidos 2 · fallidos 0")
        #expect(all[2].summary == "confirm incorrecto" && all[2].previewID == "pv_x")
        #expect(McpAuditLog(url: url).recent(limit: 1).map(\.event) == ["finished"])
        #expect(McpAuditLog(url: dir.appendingPathComponent("no-existe.log")).recent().isEmpty)
    }

    @Test func readsOnlyTheTailOfAHugeLogAndNeverModifiesIt() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("mcp-audit.log")
        let filler = String(repeating: lines[0] + "\n", count: 4000)
        let text = filler + lines[3] + "\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        let before = try Data(contentsOf: url)
        let entries = McpAuditLog(url: url).recent(limit: 3)
        #expect(entries.count == 3 && entries[0].event == "finished")
        #expect(try Data(contentsOf: url) == before)
    }
}

/// `ProcessMcpProbe` contra servidores falsos (scripts de shell); nunca el `crewdeck` real.
@Suite struct McpProbeTests {
    private func server(_ dir: URL, body: String) throws -> URL {
        let url = dir.appendingPathComponent("fake-crewdeck-\(UUID().uuidString)")
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private let good = """
        [ "$1" = mcp ] || exit 64
        while IFS= read -r line; do
          case "$line" in
            *'"method":"initialize"'*) echo '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-11-25","serverInfo":{"name":"crewdeck","version":"0.2.0"},"_meta":{"crewdeck":{"mcp_schema_version":1}}}}';;
            *'"method":"tools/list"'*) echo '{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"crewdeck_status","annotations":{"readOnlyHint":true,"destructiveHint":false}},{"name":"crewdeck_clean_apply","annotations":{"readOnlyHint":false,"destructiveHint":true}}]}}';;
          esac
        done
        """

    @Test func handshakesAndListsTools() async throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let result = try await ProcessMcpProbe(timeoutSeconds: 10).probe(binary: server(dir, body: good))
        #expect(result.serverName == "crewdeck" && result.serverVersion == "0.2.0")
        #expect(result.protocolVersion == "2025-11-25" && result.schemaVersion == 1)
        #expect(result.tools.map(\.name) == ["crewdeck_status", "crewdeck_clean_apply"])
        #expect(result.destructiveTools.map(\.name) == ["crewdeck_clean_apply"])
    }

    @Test func reportsAnOldBinaryWithoutMcp() async throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = try server(dir, body: "echo \"error: unrecognized subcommand 'mcp'\" >&2; exit 2")
        await #expect(throws: McpProbeError.exited(code: 2, detail: "error: unrecognized subcommand 'mcp'")) {
            _ = try await ProcessMcpProbe(timeoutSeconds: 10).probe(binary: old)
        }
    }

    @Test func timesOutOnASilentServerAndKillsIt() async throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let silent = try server(dir, body: "exec sleep 30")
        let started = Date()
        await #expect(throws: McpProbeError.timeout(seconds: 1)) {
            _ = try await ProcessMcpProbe(timeoutSeconds: 1).probe(binary: silent)
        }
        #expect(Date().timeIntervalSince(started) < 8)
    }

    @Test func rejectsNonJSONStdoutAndServerErrors() async throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let noisy = try server(dir, body: "echo 'hola'; sleep 5")
        await #expect(throws: McpProbeError.invalidResponse("stdout no es JSON-RPC")) {
            _ = try await ProcessMcpProbe(timeoutSeconds: 10).probe(binary: noisy)
        }
        let failing = try server(dir, body: "echo '{\"jsonrpc\":\"2.0\",\"id\":1,\"error\":{\"code\":-32600,\"message\":\"mal\"}}'; sleep 5")
        await #expect(throws: McpProbeError.server(code: -32600, message: "mal")) {
            _ = try await ProcessMcpProbe(timeoutSeconds: 10).probe(binary: failing)
        }
        await #expect(throws: McpProbeError.self) {
            _ = try await ProcessMcpProbe().probe(binary: dir.appendingPathComponent("no-existe"))
        }
    }
}
