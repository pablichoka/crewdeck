import CrewdeckKit
import Foundation

/// `McpProbing` falso: pruebas y capturas nunca lanzan el `crewdeck mcp` real.
public struct StubMcpProbe: McpProbing {
    public let outcome: Result<McpProbeResult, McpProbeError>
    /// Espera antes de contestar (para dibujar «Probando…»).
    public let delay: Duration

    public init(_ outcome: Result<McpProbeResult, McpProbeError>, delay: Duration = .zero) {
        self.outcome = outcome
        self.delay = delay
    }

    public func probe(binary: URL) async throws -> McpProbeResult {
        if delay > .zero { try await Task.sleep(for: delay) }
        return try outcome.get()
    }

    /// Las herramientas de `docs/mcp.md`; con `withApply` salen también las dos destructivas.
    public static func sample(withApply: Bool) -> McpProbeResult {
        let reading = [
            "crewdeck_status", "crewdeck_analyze", "crewdeck_clean_preview", "crewdeck_optimize_preview",
            "crewdeck_software_list", "crewdeck_core_status", "crewdeck_doctor", "crewdeck_filetype",
        ].map { McpToolInfo(name: $0, readOnly: true, destructive: false) }
        let writing = ["crewdeck_clean_apply", "crewdeck_optimize_apply"]
            .map { McpToolInfo(name: $0, readOnly: false, destructive: true) }
        return McpProbeResult(
            serverName: "crewdeck", serverVersion: "0.2.0", protocolVersion: "2025-11-25", schemaVersion: 1,
            tools: reading + (withApply ? writing : []))
    }
}
