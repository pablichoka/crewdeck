import Foundation

/// Ejecuta el `crewdeck` real con `Process` (I-02 a I-05): `--json`, stdin `/dev/null`, `PATH` fijo,
/// stdout y stderr leídos a la vez, vigilante propio y cancelación con `SIGTERM`.
public final class CLIBridge: CrewdeckRunning, @unchecked Sendable {
    /// `PATH` de una app abierta desde Finder es mínimo; con este Mole ve `brew` (1.4.8).
    public static let fixedPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// Variables que `crewdeck` puede necesitar (rutas de datos y configuración, idioma); el resto no pasa.
    static let allowedVariables = [
        "HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE", "TMPDIR",
        "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME",
    ]

    /// Entorno del proceso hijo, construido con lista blanca y `PATH` fijo; nunca el del proceso padre entero.
    static func childEnvironment(from parent: [String: String]) -> [String: String] {
        var env = parent.filter { allowedVariables.contains($0.key) }
        #if DEBUG
        // Solo desarrollo: los `crewdeck` falsos de las pruebas leen `STUB_*` y `CREWDECK_*`.
        for (key, value) in parent where key.hasPrefix("STUB_") || key.hasPrefix("CREWDECK_") { env[key] = value }
        #endif
        env["PATH"] = fixedPath
        return env
    }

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
        process.environment = Self.childEnvironment(from: baseEnvironment)
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err

        // El handler de salida y los lectores se registran ANTES de `run()`: un proceso que sale al
        // instante no se pierde (y no se usa `waitUntilExit`, que se cuelga con ellos).
        let run = ProcessRun(process, out: out, err: err)
        do {
            try process.run()
        } catch {
            run.abandonPipes()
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
            // Nietos de `mo` que sigan con las tuberías abiertas: no se espera más a su EOF.
            try? await Task.sleep(for: .seconds(1))
            run.abandonPipes()
        }
        defer { watchdog.cancel() }

        let result = await withTaskCancellationHandler {
            await run.collect()
        } onCancel: {
            run.cancel()
        }

        if run.timedOut { throw BridgeError.watchdogTimeout(seconds: Int(limit.components.seconds)) }
        if run.wasCancelled || Task.isCancelled {
            // `software uninstall` escribe, al parar, el informe parcial de lo ya movido (a la Papelera).
            if case .softwareUninstall = command,
                let partial = try? ResponseDecoder.decode(
                    stdout: result.stdout, stderr: result.stderr, exitCode: result.status, command: command, as: type)
            {
                return partial
            }
            throw BridgeError.cancelled
        }
        return try ResponseDecoder.decode(
            stdout: result.stdout, stderr: result.stderr, exitCode: result.status, command: command, as: type)
    }

    public func cancel(_ command: Command) async {
        let runs = lock.withLock { active[command] ?? [] }
        for run in runs { run.cancel() }
    }

    /// Al cerrar la app: corta las lecturas en curso. Un `--apply` confirmado se deja terminar.
    public func cancelReads() {
        let runs = lock.withLock { active.filter { !$0.key.isDestructive }.flatMap(\.value) }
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
///
/// Termina cuando el proceso salió (`terminationHandler`) y stdout y stderr llegaron a EOF o se abandonaron.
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
    private var finished = false
    private let group = DispatchGroup()
    private let stdoutReader: PipeReader
    private let stderrReader: PipeReader

    /// Registra el handler de salida y los lectores: llamar antes de `process.run()`.
    init(_ process: Process, out: Pipe, err: Pipe) {
        self.process = process
        group.enter()
        stdoutReader = PipeReader(out) { [group] in group.leave() }
        group.enter()
        stderrReader = PipeReader(err) { [group] in group.leave() }
        group.enter()
        process.terminationHandler = { [group] _ in group.leave() }
    }

    var wasCancelled: Bool { lock.withLock { cancelled } }
    var timedOut: Bool { lock.withLock { timeout } }

    /// `true` si esta llamada es la que marca el tiempo agotado (la ejecución aún no se había cerrado).
    func markTimedOut() -> Bool {
        lock.withLock {
            guard !finished else { return false }
            timeout = true
            return true
        }
    }

    func cancel() {
        lock.withLock { cancelled = true }
        terminate()
        // Si pasado el SIGTERM (y la espera de 2 s de `crewdeck`) algo sigue vivo o con tuberías abiertas, se corta.
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) { [self] in
            killIfRunning()
            abandonPipes()
        }
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    func killIfRunning() {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    /// Deja de esperar el EOF de las tuberías (nietos que las heredaron y siguen vivos).
    func abandonPipes() {
        stdoutReader.finish()
        stderrReader.finish()
    }

    /// Espera salida del proceso y EOF de ambas tuberías, leídas a la vez (sin bloqueo por búfer lleno).
    func collect() async -> Collected {
        await withCheckedContinuation { continuation in
            group.notify(queue: .global()) { [self] in
                lock.withLock { finished = true }
                continuation.resume(
                    returning: Collected(
                        stdout: stdoutReader.data, stderr: stderrReader.data, status: process.terminationStatus))
            }
        }
    }
}

/// Lee una tubería con `readabilityHandler` (sin hilo bloqueado); `onEOF` se llama una sola vez.
final class PipeReader: @unchecked Sendable {
    private let handle: FileHandle
    private let lock = NSLock()
    private var buffer = Data()
    private var done = false
    private let onEOF: @Sendable () -> Void

    init(_ pipe: Pipe, onEOF: @escaping @Sendable () -> Void) {
        handle = pipe.fileHandleForReading
        self.onEOF = onEOF
        handle.readabilityHandler = { [self] h in
            let chunk = h.availableData
            if chunk.isEmpty { finish() } else { lock.withLock { buffer.append(chunk) } }
        }
    }

    var data: Data { lock.withLock { buffer } }

    func finish() {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        guard first else { return }
        handle.readabilityHandler = nil
        onEOF()
    }
}
