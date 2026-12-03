import Foundation

public enum McpConfigError: Error, Equatable, Sendable {
    /// `mcp` aparece como clave con puntos o tabla en línea: no se edita para no duplicar claves.
    case unsupportedLayout
    case io(String)
}

/// `~/.config/crewdeck/config.toml`: la app solo cambia `[mcp] allow_apply`. El resto del fichero (tokens
/// incluidos) se conserva byte a byte y la escritura es atómica (fichero temporal y `rename`).
public struct McpConfigFile: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> McpConfigFile {
        McpConfigFile(url: home.appendingPathComponent(".config/crewdeck/config.toml"))
    }

    /// `false` si el fichero o la clave no existen.
    public func allowApply() throws -> Bool {
        guard let text = try read() else { return false }
        return Self.allowApply(in: text)
    }

    public func setAllowApply(_ value: Bool) throws {
        let current = try read() ?? ""
        let updated = try Self.setting(allowApply: value, in: current)
        guard updated != current else { return }
        try write(updated)
    }

    private func read() throws -> String? {
        let target = url.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: target.path) else { return nil }
        do {
            return try String(contentsOf: target, encoding: .utf8)
        } catch {
            throw McpConfigError.io("\(target.path): \(error.localizedDescription)")
        }
    }

    private func write(_ text: String) throws {
        let fm = FileManager.default
        let target = url.resolvingSymlinksInPath()
        let dir = target.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let permissions = (try? fm.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber) ?? NSNumber(value: 0o600)
            let temp = dir.appendingPathComponent(".config.toml.\(UUID().uuidString).tmp")
            guard fm.createFile(atPath: temp.path, contents: Data(text.utf8), attributes: [.posixPermissions: permissions]) else {
                throw McpConfigError.io("no se pudo crear \(temp.path)")
            }
            guard rename(temp.path, target.path) == 0 else {
                let reason = String(cString: strerror(errno))
                try? fm.removeItem(at: temp)
                throw McpConfigError.io("\(target.path): \(reason)")
            }
        } catch let error as McpConfigError {
            throw error
        } catch {
            throw McpConfigError.io("\(dir.path): \(error.localizedDescription)")
        }
    }

    // MARK: Edición de texto (pura)

    private struct Scan {
        var lines: [String]
        /// Rango de líneas del cuerpo de `[mcp]` (tras el encabezado), si existe.
        var body: Range<Int>?
        var layoutUnsupported = false
    }

    private static func scan(_ text: String) -> Scan {
        let lines = text.components(separatedBy: "\n")
        var result = Scan(lines: lines)
        var inMultiline: String?
        var inMcp = false
        var start: Int?
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\r")))
            if let delimiter = inMultiline {
                if raw.components(separatedBy: delimiter).count % 2 == 0 { inMultiline = nil }
                continue
            }
            if line.hasPrefix("[") {
                let name = line.drop(while: { $0 == "[" }).prefix(while: { $0 != "]" }).trimmingCharacters(in: .whitespaces)
                if inMcp, let begin = start {
                    result.body = begin..<index
                    inMcp = false
                }
                if name == "mcp" && !line.hasPrefix("[[") {
                    inMcp = true
                    start = index + 1
                } else if name == "mcp" || name.hasPrefix("mcp.") {
                    result.layoutUnsupported = true
                }
                continue
            }
            if !inMcp, !line.hasPrefix("#"), line.hasPrefix("mcp.") || line.hasPrefix("mcp ") || line.hasPrefix("mcp=") {
                result.layoutUnsupported = true
            }
            for delimiter in ["\"\"\"", "'''"] where raw.components(separatedBy: delimiter).count % 2 == 0 {
                inMultiline = delimiter
            }
        }
        if inMcp, let begin = start { result.body = begin..<lines.count }
        return result
    }

    private static func allowApplyIndex(_ scan: Scan) -> Int? {
        guard let body = scan.body else { return nil }
        return body.first { index in
            let line = scan.lines[index].trimmingCharacters(in: .whitespaces)
            return !line.hasPrefix("#") && line.range(of: #"^allow_apply\s*="#, options: .regularExpression) != nil
        }
    }

    public static func allowApply(in text: String) -> Bool {
        let scan = scan(text)
        guard let index = allowApplyIndex(scan) else { return false }
        let line = scan.lines[index]
        return line.range(of: #"^\s*allow_apply\s*=\s*true\b"#, options: .regularExpression) != nil
    }

    public static func setting(allowApply value: Bool, in text: String) throws -> String {
        let scan = scan(text)
        if scan.layoutUnsupported { throw McpConfigError.unsupportedLayout }
        let literal = value ? "true" : "false"
        var lines = scan.lines
        if let index = allowApplyIndex(scan) {
            let line = lines[index]
            guard let range = line.range(of: #"^(\s*allow_apply\s*=\s*)[^\s#\r]*"#, options: .regularExpression),
                let prefix = line[range].range(of: #"^\s*allow_apply\s*=\s*"#, options: .regularExpression)
            else { return text }
            lines[index] = String(line[range][prefix]) + literal + line[range.upperBound...]
            return lines.joined(separator: "\n")
        }
        let eol = text.contains("\r\n") ? "\r\n" : "\n"
        if let body = scan.body {
            // Tras la última línea con contenido del cuerpo, o justo después del encabezado.
            let last = body.last { !lines[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            lines.insert("allow_apply = \(literal)" + (eol == "\r\n" ? "\r" : ""), at: (last ?? body.lowerBound - 1) + 1)
            return lines.joined(separator: "\n")
        }
        var out = text
        if !out.isEmpty && !out.hasSuffix("\n") { out += eol }
        if !out.isEmpty { out += eol }
        return out + "[mcp]\(eol)allow_apply = \(literal)\(eol)"
    }
}
