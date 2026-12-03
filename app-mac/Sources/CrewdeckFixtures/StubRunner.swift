import CrewdeckKit
import Foundation

/// Ejecuta un `crewdeck` falso (`Tests/Fixtures/stubs/*.sh`) como proceso, para tests y capturas, y decodifica
/// su salida con el mismo `ResponseDecoder` que `CLIBridge`. Espera con `terminationHandler`: no usa
/// `waitUntilExit`, que a veces no vuelve si el proceso sale muy rápido.
public struct StubRunner: CrewdeckRunning {
    public let executable: URL
    public let environment: [String: String]

    public init(executable: URL, environment: [String: String] = [:]) {
        self.executable = executable
        self.environment = environment
    }

    /// `Tests/Fixtures/stubs/<name>.sh`.
    public static func stub(_ name: String, environment: [String: String] = [:]) -> StubRunner {
        let dir = FixtureRunner.fixturesRoot().deletingLastPathComponent().appendingPathComponent("stubs")
        return StubRunner(executable: dir.appendingPathComponent(name + ".sh"), environment: environment)
    }

    public func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        let process = Process()
        process.executableURL = executable
        process.arguments = command.arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: BridgeError.launchFailed("\(error)"))
            }
        }
        // Las salidas de los stubs son pequeñas: caben en el búfer de la tubería y ya están completas.
        let stdout = (try? out.fileHandleForReading.readToEnd()) ?? Data()
        let stderr = (try? err.fileHandleForReading.readToEnd()) ?? Data()
        return try ResponseDecoder.decode(stdout: stdout, stderr: stderr, exitCode: status, command: command, as: type)
    }

    public func cancel(_ command: Command) async {}
}
