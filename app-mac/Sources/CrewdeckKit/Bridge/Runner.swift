import Foundation

public struct Outcome<T: Sendable>: Sendable {
    public let data: T
    public let exitCode: Int32

    public init(data: T, exitCode: Int32) {
        self.data = data
        self.exitCode = exitCode
    }
}

public enum BridgeError: Error, Sendable, Equatable {
    case binaryNotFound(searched: [String])
    case launchFailed(String)
    case cancelled
    case watchdogTimeout(seconds: Int)
    case undecodable(detail: String)
    case incompatibleSchema(Int)
    case cli(kind: String, message: String, exitCode: Int32)
}

public protocol CrewdeckRunning: Sendable {
    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T>
    func cancel(_ command: Command) async
}

/// Interpreta la salida de `crewdeck --json` según I-04. Lo comparten `CLIBridge` y `FixtureRunner`.
public enum ResponseDecoder {
    public static func decode<T: Decodable & Sendable>(
        stdout: Data, stderr: Data = Data(), exitCode: Int32, command: Command, as type: T.Type
    ) throws -> Outcome<T> {
        let header: EnvelopeHeader
        do {
            header = try Contract.decoder.decode(EnvelopeHeader.self, from: stdout)
        } catch {
            let shown = stdout.isEmpty ? stderr : stdout
            throw BridgeError.undecodable(detail: "salida ilegible (código \(exitCode)): \(snippet(shown))")
        }
        guard header.schemaVersion == Contract.schemaVersion else {
            throw BridgeError.incompatibleSchema(header.schemaVersion)
        }
        if header.kind == "error" || header.error != nil {
            let body = header.error ?? ErrorBody(kind: "internal", message: "error sin detalle")
            throw BridgeError.cli(kind: body.kind, message: body.message, exitCode: exitCode)
        }
        guard header.kind == command.expectedKind else {
            throw BridgeError.undecodable(detail: "se esperaba `\(command.expectedKind)` y llegó `\(header.kind)`")
        }
        guard reportAllowed(exitCode, for: command) else {
            throw BridgeError.undecodable(detail: "código de salida \(exitCode) inesperado con un informe")
        }
        do {
            guard let data = try Contract.decoder.decode(Envelope<T>.self, from: stdout).data else {
                throw BridgeError.undecodable(detail: "el informe no trae `data`")
            }
            return Outcome(data: data, exitCode: exitCode)
        } catch let error as BridgeError {
            throw error
        } catch {
            throw BridgeError.undecodable(detail: "\(error)")
        }
    }

    /// Códigos que traen informe: 0 siempre; 3 con `--apply`; 8 y 9 en `doctor` (I-04).
    static func reportAllowed(_ code: Int32, for command: Command) -> Bool {
        switch code {
        case 0: return true
        case 3: return command.isApply
        // Desinstalar con algún resto fallido: informe parcial con salida 1 (contracts/v1.md §5.6).
        case 1:
            if case .softwareUninstall = command { return true }
            // Alguna instantánea que no se dejó borrar: informe parcial con salida 1 (§5.7).
            if case .snapshots = command { return command.isApply }
            return false
        // Desinstalar cancelado (SIGTERM = 143, SIGINT = 130): informe parcial de lo ya movido.
        case 130, 143:
            if case .softwareUninstall = command { return true }
            return false
        case 8, 9: return command == .doctor
        default: return false
        }
    }

    static func snippet(_ data: Data) -> String {
        let text = String(decoding: data.prefix(200), as: UTF8.self)
        return text.isEmpty ? "(vacía)" : text
    }
}
