import Foundation

public struct McpToolInfo: Equatable, Sendable, Identifiable {
    public let name: String
    public let readOnly: Bool
    public let destructive: Bool
    public var id: String { name }

    public init(name: String, readOnly: Bool, destructive: Bool) {
        self.name = name
        self.readOnly = readOnly
        self.destructive = destructive
    }
}

public struct McpProbeResult: Equatable, Sendable {
    public let serverName: String
    public let serverVersion: String
    public let protocolVersion: String
    /// `_meta.crewdeck.mcp_schema_version` de `initialize`.
    public let schemaVersion: Int?
    public let tools: [McpToolInfo]

    public var destructiveTools: [McpToolInfo] { tools.filter(\.destructive) }

    public init(
        serverName: String, serverVersion: String, protocolVersion: String, schemaVersion: Int?, tools: [McpToolInfo]
    ) {
        self.serverName = serverName
        self.serverVersion = serverVersion
        self.protocolVersion = protocolVersion
        self.schemaVersion = schemaVersion
        self.tools = tools
    }
}

public enum McpProbeError: Error, Equatable, Sendable {
    case launchFailed(String)
    case timeout(seconds: Int)
    /// El proceso terminó antes de contestar; `detail` es lo último de stderr.
    case exited(code: Int32, detail: String)
    case invalidResponse(String)
    case server(code: Int, message: String)
}

public protocol McpProbing: Sendable {
    func probe(binary: URL) async throws -> McpProbeResult
}

/// Lanza `crewdeck mcp` como proceso hijo, hace `initialize` y `tools/list` y lo cierra. No llama a ninguna
/// herramienta: nada de lo que hace cambia el sistema.
public struct ProcessMcpProbe: McpProbing {
    public static let protocolVersion = "2025-11-25"
    public let timeoutSeconds: Int

    public init(timeoutSeconds: Int = 10) {
        self.timeoutSeconds = timeoutSeconds
    }

    public func probe(binary: URL) async throws -> McpProbeResult {
        let seconds = timeoutSeconds
        return try await Task.detached { try Self.run(binary: binary, timeoutSeconds: seconds) }.value
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() {
            lock.lock()
            value = true
            lock.unlock()
        }
        var isSet: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    static func run(binary: URL, timeoutSeconds: Int) throws -> McpProbeResult {
        let process = Process()
        process.executableURL = binary
        process.arguments = ["mcp"]
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        // Un servidor que ya salió cierra la tubería: SIGPIPE no debe tumbar la app.
        signal(SIGPIPE, SIG_IGN)
        do { try process.run() } catch { throw McpProbeError.launchFailed(error.localizedDescription) }

        let timedOut = Flag()
        let watchdog = DispatchWorkItem {
            timedOut.set()
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(timeoutSeconds), execute: watchdog)
        defer {
            watchdog.cancel()
            try? stdin.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }

        let requests = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"\#(protocolVersion)","capabilities":{},"clientInfo":{"name":"crewdeck-app","version":"1"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
        ]
        try? stdin.fileHandleForWriting.write(contentsOf: Data((requests.joined(separator: "\n") + "\n").utf8))

        var initResult: [String: Any]?
        var listResult: [String: Any]?
        var buffer = Data()
        let reader = stdout.fileHandleForReading
        while listResult == nil {
            let chunk = reader.availableData
            if chunk.isEmpty {
                if timedOut.isSet { throw McpProbeError.timeout(seconds: timeoutSeconds) }
                process.waitUntilExit()
                let tail = String(data: stderr.fileHandleForReading.availableData, encoding: .utf8) ?? ""
                throw McpProbeError.exited(code: process.terminationStatus, detail: lastLines(tail))
            }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer.removeSubrange(buffer.startIndex...newline)
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                    throw McpProbeError.invalidResponse("stdout no es JSON-RPC")
                }
                if let error = object["error"] as? [String: Any] {
                    throw McpProbeError.server(
                        code: error["code"] as? Int ?? 0, message: error["message"] as? String ?? "sin mensaje")
                }
                switch object["id"] as? Int {
                case 1: initResult = object["result"] as? [String: Any]
                case 2: listResult = object["result"] as? [String: Any]
                default: break
                }
            }
        }
        guard let initResult, let listResult else { throw McpProbeError.invalidResponse("falta `initialize`") }
        return try parse(initialize: initResult, toolsList: listResult)
    }

    private static func lastLines(_ text: String) -> String {
        text.split(separator: "\n").suffix(3).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Separado de `run` para probar el formato sin lanzar nada.
    static func parse(initialize: [String: Any], toolsList: [String: Any]) throws -> McpProbeResult {
        guard let version = initialize["protocolVersion"] as? String,
            let info = initialize["serverInfo"] as? [String: Any], let name = info["name"] as? String
        else { throw McpProbeError.invalidResponse("`initialize` sin protocolVersion o serverInfo") }
        guard let tools = toolsList["tools"] as? [[String: Any]] else {
            throw McpProbeError.invalidResponse("`tools/list` sin `tools`")
        }
        let meta = (initialize["_meta"] as? [String: Any])?["crewdeck"] as? [String: Any]
        return McpProbeResult(
            serverName: name, serverVersion: info["version"] as? String ?? "?", protocolVersion: version,
            schemaVersion: meta?["mcp_schema_version"] as? Int,
            tools: tools.compactMap { tool in
                guard let toolName = tool["name"] as? String else { return nil }
                let hints = tool["annotations"] as? [String: Any]
                return McpToolInfo(
                    name: toolName, readOnly: hints?["readOnlyHint"] as? Bool ?? false,
                    destructive: hints?["destructiveHint"] as? Bool ?? false)
            })
    }
}
