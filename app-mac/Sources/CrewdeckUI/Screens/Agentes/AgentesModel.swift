import AppKit
import CrewdeckKit
import Foundation
import Observation

/// Modelo de Agentes (MCP): dónde está `crewdeck mcp`, los bloques para conectarlo, el interruptor
/// `[mcp] allow_apply` del `config.toml`, el registro de auditoría y «Probar conexión». La app no mantiene
/// ningún servidor: la prueba lo lanza, le pregunta qué herramientas tiene y lo cierra.
@Observable @MainActor
public final class AgentesModel {
    public enum ProbeState: Equatable, Sendable {
        case idle
        case running
        case done(McpProbeResult)
        case failed(String)
    }

    /// Entradas del registro que se muestran.
    public static let auditLimit = 8

    public private(set) var binary: URL?
    /// Rutas que se miraron (para el error de binario ausente).
    public private(set) var searched: [String] = []
    public private(set) var allowApply = false
    /// Hoja de confirmación abierta antes de activar `allow_apply`.
    public private(set) var confirmingEnable = false
    public private(set) var configError: String?
    public private(set) var audit: [McpAuditEntry] = []
    public private(set) var probeState: ProbeState = .idle
    public private(set) var probeStartedAt: Date?
    /// Cliente cuyo bloque se acaba de copiar (2 s).
    public private(set) var copied: McpSnippets.Client?

    private let locator: Locator
    private let config: McpConfigFile
    private let auditLog: McpAuditLog
    private let prober: any McpProbing
    private let copyText: @MainActor (String) -> Void
    private let copiedSeconds: Double

    public init(
        locator: Locator = Locator(), config: McpConfigFile = .standard(), auditLog: McpAuditLog = .standard(),
        probe: any McpProbing = ProcessMcpProbe(), copiedSeconds: Double = 2,
        copy: @escaping @MainActor (String) -> Void = AgentesModel.copyToPasteboard
    ) {
        self.locator = locator
        self.config = config
        self.auditLog = auditLog
        self.prober = probe
        self.copiedSeconds = copiedSeconds
        copyText = copy
    }

    public static let copyToPasteboard: @MainActor (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Vuelve a mirar el binario, el `config.toml` y el registro (⌘R).
    public func refresh() async {
        do {
            binary = try locator.locate()
            searched = []
        } catch BridgeError.binaryNotFound(let list) {
            binary = nil
            searched = list
        } catch {
            binary = nil
        }
        do {
            allowApply = try config.allowApply()
            configError = nil
        } catch {
            configError = Self.message(for: error)
        }
        audit = auditLog.recent(limit: Self.auditLimit)
    }

    // MARK: Bloques de configuración

    public var binaryPath: String? { binary?.path }

    public func snippet(for client: McpSnippets.Client) -> String? {
        binaryPath.map { McpSnippets.text(for: client, binary: $0) }
    }

    public func copy(_ client: McpSnippets.Client) {
        guard let text = snippet(for: client) else { return }
        copyText(text)
        copied = client
        let seconds = copiedSeconds
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if self?.copied == client { self?.copied = nil }
        }
    }

    // MARK: allow_apply

    /// Desactivar es inmediato; activar pide confirmación antes de escribir nada.
    public func setAllowApply(_ on: Bool) {
        if on {
            guard !allowApply else { return }
            confirmingEnable = true
        } else {
            confirmingEnable = false
            write(false)
        }
    }

    public func confirmEnable() {
        guard confirmingEnable else { return }
        confirmingEnable = false
        write(true)
    }

    public func cancelEnable() {
        confirmingEnable = false
    }

    private func write(_ value: Bool) {
        do {
            try config.setAllowApply(value)
            allowApply = value
            configError = nil
        } catch {
            configError = Self.message(for: error)
        }
    }

    static func message(for error: Error) -> String {
        switch error as? McpConfigError {
        case .unsupportedLayout:
            return "El config.toml define `mcp` de una forma que la app no edita. Cambia `allow_apply` a mano en la tabla [mcp]."
        case .io(let detail):
            return "No se pudo leer o escribir config.toml: \(detail)"
        case nil:
            return "config.toml: \(error.localizedDescription)"
        }
    }

    // MARK: Probar conexión

    public var isProbing: Bool { probeState == .running }

    public func probe() async {
        guard !isProbing else { return }
        guard let binary else {
            probeState = .failed("No hay binario de crewdeck que probar.")
            return
        }
        probeState = .running
        probeStartedAt = Date()
        do {
            probeState = .done(try await prober.probe(binary: binary))
        } catch let error as McpProbeError {
            probeState = .failed(Self.message(for: error))
        } catch {
            probeState = .failed("\(error.localizedDescription)")
        }
    }

    static func message(for error: McpProbeError) -> String {
        switch error {
        case .launchFailed(let detail): return "No se pudo lanzar crewdeck: \(detail)"
        case .timeout(let seconds): return "`crewdeck mcp` no contestó en \(seconds) s."
        case .exited(let code, let detail):
            if detail.contains("unrecognized subcommand") {
                return "Este crewdeck no incluye `mcp`: es anterior al servidor. Instala o empaqueta una versión que lo traiga."
            }
            return "`crewdeck mcp` terminó con código \(code)\(detail.isEmpty ? "" : ": \(detail)")."
        case .invalidResponse(let detail): return "Respuesta MCP inválida: \(detail)"
        case .server(let code, let message): return "El servidor devolvió un error (\(code)): \(message)"
        }
    }

    /// Resumen de la prueba hecha: cuántas herramientas, y si alguna es destructiva.
    public func verdict(for result: McpProbeResult) -> String {
        let count = result.tools.count
        let destructive = result.destructiveTools.count
        var text = "Funciona: \(count) herramienta\(count == 1 ? "" : "s")"
        text += destructive == 0 ? ", todas de solo lectura." : ", \(destructive) destructiva\(destructive == 1 ? "" : "s")."
        if let version = result.schemaVersion, version != McpSnippets.expectedSchemaVersion {
            text += " Contrato MCP v\(version), pero esta app espera v\(McpSnippets.expectedSchemaVersion)."
        }
        return text
    }
}
