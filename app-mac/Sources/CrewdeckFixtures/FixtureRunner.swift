import CrewdeckKit
import Foundation

/// Implementa `CrewdeckRunning` leyendo `Tests/Fixtures/crewdeck/<plataforma>/` (tests y capturas).
/// Decodifica con el mismo `ResponseDecoder` que `CLIBridge`, con el código de salida del `.exit` vecino.
public struct FixtureRunner: CrewdeckRunning {
    public let directory: URL
    /// Nombre de fichero (sin `.json`) que sustituye al de la orden; para forzar errores en pruebas.
    public let overrides: [Command: String]

    public init(directory: URL, overrides: [Command: String] = [:]) {
        self.directory = directory
        self.overrides = overrides
    }

    /// `platform`: `macos`, `linux` o `linux-arch`. `CREWDECK_FIXTURES` apunta a `…/Fixtures/crewdeck`.
    public init(platform: String = "macos", overrides: [Command: String] = [:]) {
        self.init(directory: Self.fixturesRoot().appendingPathComponent(platform), overrides: overrides)
    }

    public static func fixturesRoot() -> URL {
        if let env = ProcessInfo.processInfo.environment["CREWDECK_FIXTURES"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        // …/app-mac/Sources/CrewdeckFixtures/FixtureRunner.swift → …/app-mac
        var url = URL(fileURLWithPath: "\(#filePath)")
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("Tests/Fixtures/crewdeck")
    }

    public static func fileName(for command: Command) -> String {
        switch command {
        case .status: return "status"
        case .analyze: return "analyze"
        case .clean(let apply, _): return apply ? "clean-applied" : "clean"
        case .optimize(let apply, _): return apply ? "optimize-applied" : "optimize"
        case .software: return "software"
        case .softwareLeftovers: return "software-leftovers"
        case .softwareUninstall: return "software-uninstall"
        case .snapshots(let dates): return dates.isEmpty ? "snapshots" : "snapshots-applied"
        case .coreStatus: return "core-status"
        case .doctor: return "doctor"
        }
    }

    public func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        // Las muestras no distinguen qué tareas de administrador se pidieron.
        let key: Command =
            switch command {
            case .clean(let apply, _): .clean(apply: apply)
            case .optimize(let apply, _): .optimize(apply: apply)
            default: command
            }
        let name = overrides[key] ?? Self.fileName(for: command)
        let json = directory.appendingPathComponent(name + ".json")
        guard let stdout = try? Data(contentsOf: json) else {
            throw BridgeError.launchFailed("falta la muestra \(json.path)")
        }
        let exitText = try? String(contentsOf: directory.appendingPathComponent(name + ".exit"), encoding: .utf8)
        let code = Int32(exitText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        return try ResponseDecoder.decode(stdout: stdout, exitCode: code, command: command, as: type)
    }

    public func cancel(_ command: Command) async {}
}
