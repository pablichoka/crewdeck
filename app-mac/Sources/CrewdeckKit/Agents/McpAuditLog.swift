import Foundation

/// Una línea de `~/.local/share/crewdeck/mcp-audit.log` (core/src/mcp/apply.rs): fecha, evento, herramienta,
/// vista previa y detalle (sin rutas ni contenido).
public struct McpAuditEntry: Equatable, Sendable, Identifiable {
    public let id: Int
    public let date: Date
    public let event: String
    public let tool: String
    public let previewID: String?
    public let summary: String
}

/// Solo lectura: nunca escribe ni recorta el registro.
public struct McpAuditLog: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> McpAuditLog {
        McpAuditLog(url: home.appendingPathComponent(".local/share/crewdeck/mcp-audit.log"))
    }

    /// Las últimas `limit` entradas, la más reciente primero. Fichero ausente es lista vacía; las líneas
    /// ilegibles se saltan. Lee como mucho los últimos 256 KiB.
    public func recent(limit: Int = 10) -> [McpAuditEntry] {
        guard limit > 0, let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let window: UInt64 = 256 * 1024
        guard let size = try? handle.seekToEnd() else { return [] }
        let start = size > window ? size - window : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), var text = String(data: data, encoding: .utf8) else { return [] }
        if start > 0, let newline = text.firstIndex(of: "\n") { text = String(text[text.index(after: newline)...]) }
        let entries = text.split(separator: "\n").enumerated().compactMap { Self.parse(String($1), index: $0) }
        return Array(entries.suffix(limit).reversed())
    }

    static func parse(_ line: String, index: Int) -> McpAuditEntry? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
            let ts = object["ts"] as? Double, let event = object["event"] as? String,
            let tool = object["tool"] as? String
        else { return nil }
        let detail = object["detail"] as? [String: Any] ?? [:]
        return McpAuditEntry(
            id: index, date: Date(timeIntervalSince1970: ts), event: event, tool: tool,
            previewID: object["preview_id"] as? String, summary: summary(detail))
    }

    private static let labels: [(key: String, label: String)] = [
        ("reason", ""), ("outcome", ""), ("error_kind", "causa"), ("items", "elementos"), ("done", "hechos"),
        ("skipped", "omitidos"), ("failed", "fallidos"), ("bytes", "bytes"),
    ]

    static func summary(_ detail: [String: Any]) -> String {
        labels.compactMap { key, label in
            guard let value = detail[key] else { return nil }
            let text = "\(value)"
            return label.isEmpty ? text : "\(label) \(text)"
        }.joined(separator: " · ")
    }
}
