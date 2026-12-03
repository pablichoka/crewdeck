import Foundation

/// Ejecuta el `crewdeck` real con `Process` (I-02 a I-05): `--json`, stdin `/dev/null`, `PATH` fijo,
/// stdout y stderr leídos a la vez, vigilante propio y cancelación con `SIGTERM`.
public final class CLIBridge: CrewdeckRunning, @unchecked Sendable {
    /// `PATH` de una app abierta desde Finder es mínimo; con este Mole ve `brew` (1.4.8).
    public static let fixedPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    private let locator: Locator
    private let baseEnvironment: [String: String]
    private let watchdogOverride: Duration?
    private let lock = NSLock()
    private var active: [Command: [ProcessRun]] = [:]

    /// - Parameter watchdogOverride: sustituye el vigilante de `Command.watchdog` (solo pruebas).
    public init(
        locator: Locator = Locator(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        watchdogOverride: Duration? = nil
    ) {
        self.locator = locator
        self.baseEnvironment = environment
        self.watchdogOverride = watchdogOverride
    }

    public func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        let binary = try locator.locate()
        let process = Process()
        process.executableURL = binary
        process.arguments = command.arguments
        var env = baseEnvironment
        env["PATH"] = Self.fixedPath
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err

        let run = ProcessRun(process)
        do {
            try process.run()
        } catch {
            throw BridgeError.launchFailed(error.localizedDescription)
        }
        register(command, run)
        defer { unregister(command, run) }

        let limit = watchdogOverride ?? command.watchdog
        let watchdog = Task {
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled, run.markTimedOut() else { return }
            run.terminate()
            try? await Task.sleep(for: .seconds(5))
            run.killIfRunning()
        }
        defer { watchdog.cancel() }

        let result = await withTaskCancellationHandler {
            await run.collect(out: out, err: err)
        } onCancel: {
            run.cancel()
        }

        if run.timedOut { throw BridgeError.watchdogTimeout(seconds: Int(limit.components.seconds)) }
        if run.wasCancelled || Task.isCancelled { throw BridgeError.cancelled }
        return try ResponseDecoder.decode(
            stdout: result.stdout, stderr: result.stderr, exitCode: result.status, command: command, as: type)
    }

    public func cancel(_ command: Command) async {
        let runs = lock.withLock { active[command] ?? [] }
        for run in runs { run.cancel() }
    }

    private func register(_ command: Command, _ run: ProcessRun) {
        lock.withLock { active[command, default: []].append(run) }
    }

    private func unregister(_ command: Command, _ run: ProcessRun) {
        lock.withLock {
            active[command]?.removeAll { $0 === run }
            if active[command]?.isEmpty == true { active[command] = nil }
        }
    }
}

/// Un proceso en marcha con sus marcas de cancelación y tiempo agotado.
final class ProcessRun: @unchecked Sendable {
    struct Collected: Sendable {
        let stdout: Data
        let stderr: Data
        let status: Int32
    }

    private let process: Process
    private let lock = NSLock()
    private var cancelled = false
    private var timeout = false

    init(_ process: Process) { self.process = process }

    var wasCancelled: Bool { lock.withLock { cancelled } }
    var timedOut: Bool { lock.withLock { timeout } }

    /// `true` si esta llamada es la que marca el tiempo agotado (el proceso seguía vivo).
    func markTimedOut() -> Bool {
        lock.withLock {
            guard process.isRunning else { return false }
            timeout = true
            return true
        }
    }

    func cancel() {
        lock.withLock { cancelled = true }
        terminate()
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    func killIfRunning() {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    /// Lee stdout y stderr a la vez (sin bloqueo por búfer lleno) y espera la salida.
    func collect(out: Pipe, err: Pipe) async -> Collected {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let box = Box()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    box.stdout = (try? out.fileHandleForReading.readToEnd()) ?? Data()
                    group.leave()
                }
                group.enter()
                DispatchQueue.global().async {
                    box.stderr = (try? err.fileHandleForReading.readToEnd()) ?? Data()
                    group.leave()
                }
                self.process.waitUntilExit()
                group.wait()
                continuation.resume(
                    returning: Collected(stdout: box.stdout, stderr: box.stderr, status: self.process.terminationStatus))
            }
        }
    }

    private final class Box: @unchecked Sendable {
        var stdout = Data()
        var stderr = Data()
    }
}
