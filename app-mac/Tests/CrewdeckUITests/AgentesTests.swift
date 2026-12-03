import CrewdeckFixtures
import CrewdeckKit
import Foundation
import SwiftUI
import Testing

@testable import CrewdeckUI

/// Modelo de Agentes con carpeta temporal, ejecutable falso y sonda falsa: ni el `config.toml`, ni el registro,
/// ni el `crewdeck` del usuario se tocan.
@MainActor
private struct Rig {
    let dir: URL
    let model: AgentesModel
    let config: McpConfigFile
    var copies: Box = Box()

    final class Box: @unchecked Sendable { var texts: [String] = [] }

    init(binary: Bool = true, probe: any McpProbing = StubMcpProbe(.success(StubMcpProbe.sample(withApply: false)))) throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-agentes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var bin: String?
        if binary {
            let url = dir.appendingPathComponent("crewdeck")
            try "#!/bin/sh\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            bin = url.path
        }
        config = McpConfigFile(url: dir.appendingPathComponent("config/config.toml"))
        let box = copies
        model = AgentesModel(
            locator: Locator(environment: [:], explicitBinary: bin, bundleHelper: nil, home: dir),
            config: config, auditLog: McpAuditLog(url: dir.appendingPathComponent("mcp-audit.log")),
            probe: probe, copiedSeconds: 0.05, copy: { box.texts.append($0) })
    }

    func cleanup() { try? FileManager.default.removeItem(at: dir) }
}

@Suite @MainActor struct AgentesTests {
    @Test func routeIsTheEighthWithItsOwnAccentAndShortcut() {
        #expect(Route.allCases.count == 8 && Route.helpers.count == 5)
        #expect(Route.agentes.shortcutLabel == "⌘6" && Route.agentes.command == nil)
        #expect(Route.agentes.accent == Theme.orange)
        let keys = Route.allCases.map { String($0.shortcut.character) }
        #expect(Set(keys).count == keys.count)
    }

    @Test func spritesExistForBothFrames() {
        #expect(Monigote.image(id: "agentes", frame: 1) != nil && Monigote.image(id: "agentes", frame: 2) != nil)
    }

    @Test func startsDisabledAndShowsTheLocatedBinary() async throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        await rig.model.refresh()
        #expect(rig.model.binaryPath == rig.dir.appendingPathComponent("crewdeck").path)
        #expect(rig.model.allowApply == false && rig.model.audit.isEmpty && rig.model.probeState == .idle)
        #expect(!FileManager.default.fileExists(atPath: rig.config.url.path), "abrir la pantalla no escribe nada")
    }

    @Test func missingBinaryListsWhatWasSearchedAndHidesTheBlocks() async throws {
        let rig = try Rig(binary: false)
        defer { rig.cleanup() }
        await rig.model.refresh()
        #expect(rig.model.binary == nil && rig.model.searched == [rig.dir.appendingPathComponent(".local/bin/crewdeck").path])
        #expect(rig.model.snippet(for: .claudeCode) == nil)
        await rig.model.probe()
        #expect(rig.model.probeState == .failed("No hay binario de crewdeck que probar."))
    }

    @Test func copyPutsTheBlockOnTheClipboardAndConfirmsBriefly() async throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        await rig.model.refresh()
        rig.model.copy(.claudeCode)
        #expect(rig.copies.texts == ["claude mcp add crewdeck -- \(rig.dir.path)/crewdeck mcp"])
        #expect(rig.model.copied == .claudeCode)
        for _ in 0..<100 where rig.model.copied != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(rig.model.copied == nil)
    }

    @Test func enablingNeedsConfirmationAndOnlyThenWritesTheConfig() async throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        try FileManager.default.createDirectory(at: rig.config.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = "token = \"ghp_NOT_A_REAL_TOKEN\"\nprofile = \"cli\"\n"
        try original.write(to: rig.config.url, atomically: true, encoding: .utf8)
        await rig.model.refresh()

        rig.model.setAllowApply(true)
        #expect(rig.model.confirmingEnable && rig.model.allowApply == false)
        #expect(try String(contentsOf: rig.config.url, encoding: .utf8) == original, "sin confirmar no se escribe")
        rig.model.cancelEnable()
        let afterCancel = try rig.config.allowApply()
        #expect(!rig.model.confirmingEnable && afterCancel == false)

        rig.model.setAllowApply(true)
        rig.model.confirmEnable()
        let enabledOnDisk = try rig.config.allowApply()
        #expect(rig.model.allowApply && enabledOnDisk)
        let text = try String(contentsOf: rig.config.url, encoding: .utf8)
        #expect(text.hasPrefix(original) && text.contains("allow_apply = true"))

        rig.model.setAllowApply(false)
        let disabledOnDisk = try rig.config.allowApply()
        #expect(rig.model.allowApply == false && disabledOnDisk == false)
        #expect(try String(contentsOf: rig.config.url, encoding: .utf8).hasPrefix(original))
    }

    @Test func unreadableLayoutSurfacesAnErrorAndLeavesTheFileAlone() async throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        try FileManager.default.createDirectory(at: rig.config.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "mcp = { allow_apply = false }\n".write(to: rig.config.url, atomically: true, encoding: .utf8)
        await rig.model.refresh()
        rig.model.setAllowApply(true)
        rig.model.confirmEnable()
        #expect(rig.model.allowApply == false && rig.model.configError?.contains("a mano") == true)
        #expect(try String(contentsOf: rig.config.url, encoding: .utf8) == "mcp = { allow_apply = false }\n")
    }

    @Test func probeShowsToolsAndFlagsDestructiveOnes() async throws {
        let rig = try Rig(probe: StubMcpProbe(.success(StubMcpProbe.sample(withApply: true))))
        defer { rig.cleanup() }
        await rig.model.refresh()
        await rig.model.probe()
        guard case .done(let result) = rig.model.probeState else { Issue.record("sin resultado"); return }
        #expect(result.tools.count == 10)
        #expect(rig.model.verdict(for: result) == "Funciona: 10 herramientas, 2 destructivas.")
        #expect(rig.model.verdict(for: StubMcpProbe.sample(withApply: false)) == "Funciona: 8 herramientas, todas de solo lectura.")
    }

    @Test func probeFailuresReadInPlainSpanish() async throws {
        let old = McpProbeError.exited(code: 2, detail: "error: unrecognized subcommand 'mcp'")
        #expect(AgentesModel.message(for: old).contains("no incluye `mcp`"))
        #expect(AgentesModel.message(for: .timeout(seconds: 10)) == "`crewdeck mcp` no contestó en 10 s.")
        let rig = try Rig(probe: StubMcpProbe(.failure(old)))
        defer { rig.cleanup() }
        await rig.model.refresh()
        await rig.model.probe()
        guard case .failed(let message) = rig.model.probeState else { Issue.record("debía fallar"); return }
        #expect(message.contains("anterior al servidor"))
    }

    @Test func probeRunsOnceAtATime() async throws {
        let rig = try Rig(probe: StubMcpProbe(.success(StubMcpProbe.sample(withApply: false)), delay: .milliseconds(200)))
        defer { rig.cleanup() }
        await rig.model.refresh()
        async let first: Void = rig.model.probe()
        try await Task.sleep(for: .milliseconds(50))
        #expect(rig.model.isProbing)
        await rig.model.probe()  // ignorada: ya hay una en curso
        await first
        guard case .done = rig.model.probeState else { Issue.record("debía terminar"); return }
    }

    @Test func screenAndShellBuildWithFakes() async throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        await rig.model.refresh()
        _ = AgentesScreen(model: rig.model)
        let models = ScreenModels(runner: FixtureRunner(platform: "macos"), agentes: rig.model)
        _ = RouteContent(route: .agentes, models: models)
        await models.refresh(.agentes)
    }
}
