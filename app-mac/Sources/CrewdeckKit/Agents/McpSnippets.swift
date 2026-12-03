import Foundation

/// Bloques «copiar configuración» de `crewdeck mcp` (docs/mcp.md, «Conectarlo») con la ruta absoluta del binario.
public enum McpSnippets {
    /// Versión de `mcp_schema_version` (contracts/mcp.md) que espera esta app.
    public static let expectedSchemaVersion = 1

    public enum Client: String, CaseIterable, Identifiable, Sendable {
        case claudeDesktop, claudeCode, hermes

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .claudeDesktop: return "Claude Desktop"
            case .claudeCode: return "Claude Code"
            case .hermes: return "Hermes"
            }
        }

        /// Dónde se pega el bloque.
        public var destination: String {
            switch self {
            case .claudeDesktop: return "~/Library/Application Support/Claude/claude_desktop_config.json (reinicia la app)"
            case .claudeCode: return "En una terminal"
            case .hermes: return "~/.hermes/config.yaml"
            }
        }
    }

    public static func text(for client: Client, binary: String) -> String {
        switch client {
        case .claudeDesktop: return claudeDesktop(binary: binary)
        case .claudeCode: return claudeCode(binary: binary)
        case .hermes: return hermes(binary: binary)
        }
    }

    public static func claudeDesktop(binary: String) -> String {
        """
        {
          "mcpServers": {
            "crewdeck": {
              "command": \(quoted(binary)),
              "args": ["mcp"]
            }
          }
        }
        """
    }

    public static func claudeCode(binary: String) -> String {
        "claude mcp add crewdeck -- \(shellQuoted(binary)) mcp"
    }

    public static func hermes(binary: String) -> String {
        """
        mcp_servers:
          crewdeck:
            command: \(quoted(binary))
            args: ["mcp"]
        """
    }

    /// Cadena JSON (también válida como escalar YAML entre comillas dobles).
    static func quoted(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value), var text = String(data: data, encoding: .utf8) else {
            return "\"\(value)\""
        }
        text = text.replacingOccurrences(of: "\\/", with: "/")
        return text
    }

    /// Comillas simples solo si la ruta tiene algo que el shell interpretaría.
    static func shellQuoted(_ value: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")
        if !value.isEmpty, value.unicodeScalars.allSatisfy({ safe.contains($0) }) { return value }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
