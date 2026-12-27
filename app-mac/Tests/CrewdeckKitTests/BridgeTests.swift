import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

/// `CLIBridge` contra los `crewdeck` falsos de `Tests/Fixtures/stubs`.
@Suite struct BridgeTests {
    static let stubs = FixtureRunner.fixturesRoot().deletingLastPathComponent().appendingPathComponent("stubs")

    static func bridge(
        _ stub: String, environment: [String: String] = [:], watchdog: Duration? = nil
    ) -> CLIBridge {
        let bin = stubs.appendingPathComponent(stub + ".sh").path
        var env = environment
        env["CREWDECK_BIN"] = bin
        return CLIBridge(
            locator: Locator(environment: env, bundleHelper: nil, home: URL(fileURLWithPath: "/nonexistent")),
            environment: env, watchdogOverride: watchdog)
    }

    static func scratchFile(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-\(UUID().uuidString)-\(name)")
    }

    @Test func code0DecodesTheReport() async throws {
        let outcome = try await Self.bridge("exit0").run(.status, as: Status.self)
        #expect(outcome.exitCode == 0)
        #expect(!outcome.data.host.isEmpty)
    }

    @Test func code1IsBackendFailed() async {
        await expectCLI("exit1", .status, kind: "backend_failed", code: 1)
    }

    @Test func code3WithReportIsAnOutcome() async throws {
        let outcome = try await Self.bridge("exit3-report").run(.clean(apply: true), as: ActionReport.self)
        #expect(outcome.exitCode == 3)
        #expect(outcome.data.items.allSatisfy { $0.status == .skipped && $0.detail == detailNeedsPrivileges })
    }

    @Test func code3WithErrorIsAnError() async {
        await expectCLI("exit3-error", .clean(apply: true), kind: "needs_privileges", code: 3)
    }

    @Test func code3ReportWithoutApplyIsRejected() async {
        await #expect {
            _ = try await Self.bridge("exit3-report").run(.clean(apply: false), as: ActionReport.self)
        } throws: { error in
            guard case .undecodable? = error as? BridgeError else { return false }
            return true
        }
    }

    @Test func code4IsUnsupported() async {
        await expectCLI("exit4", .software, kind: "unsupported_on_platform", code: 4)
    }

    @Test func code5IsBackendUnavailable() async {
        await expectCLI("exit5", .status, kind: "backend_unavailable", code: 5)
    }

    @Test func doctorCodes8And9CarryAReport() async throws {
        let warn = try await Self.bridge("exit8").run(.doctor, as: DoctorReport.self)
        #expect(warn.exitCode == 8)
        #expect(warn.data.summary.warn > 0)
        let failed = try await Self.bridge("exit9").run(.doctor, as: DoctorReport.self)
        #expect(failed.exitCode == 9)
        #expect(failed.data.summary.error > 0)
    }

    @Test func garbageStdoutIsUndecodable() async {
        await #expect {
            _ = try await Self.bridge("garbage").run(.status, as: Status.self)
        } throws: { error in
            guard case .undecodable? = error as? BridgeError else { return false }
            return true
        }
    }

    @Test func schemaVersion2IsIncompatible() async {
        await #expect(throws: BridgeError.incompatibleSchema(2)) {
            _ = try await Self.bridge("schema2").run(.status, as: Status.self)
        }
    }

    @Test func watchdogKillsTheProcess() async throws {
        let pidFile = Self.scratchFile("pid")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let bridge = Self.bridge("sleep", environment: ["STUB_PIDFILE": pidFile.path], watchdog: .seconds(3))
        await #expect(throws: BridgeError.watchdogTimeout(seconds: 3)) {
            _ = try await bridge.run(.status, as: Status.self)
        }
        try await expectDead(pidFile)
    }

    @Test func cancelStopsTheProcess() async throws {
        let pidFile = Self.scratchFile("pid")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let bridge = Self.bridge("sleep", environment: ["STUB_PIDFILE": pidFile.path])
        let task = Task { try await bridge.run(.status, as: Status.self) }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: pidFile.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        await bridge.cancel(.status)
        await #expect(throws: BridgeError.cancelled) { _ = try await task.value }
        try await expectDead(pidFile)
    }

    /// Cancelar un `software uninstall` no tira lo ya movido: el núcleo escribe el informe parcial con
    /// salida 143 y el puente lo entrega (en cualquier otra orden, cancelar sigue siendo `cancelled`).
    @Test func cancellingAnUninstallDeliversThePartialReport() async throws {
        let pidFile = Self.scratchFile("pid")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let bridge = Self.bridge("cancel-uninstall", environment: ["STUB_PIDFILE": pidFile.path])
        let command = Command.softwareUninstall(app: "/Applications/Foo.app", items: [])
        let task = Task { try await bridge.run(command, as: SoftwareUninstall.self) }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: pidFile.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(200))
        await bridge.cancel(command)
        let outcome = try await task.value
        #expect(outcome.exitCode == 143 && outcome.data.cancelled == true)
        #expect(outcome.data.items.map(\.status) == [.done, .pending])
        #expect(outcome.data.items[0].trashPath == "/Users/user/.Trash/Foo.app")
        try await expectDead(pidFile)
    }

    @Test func passesJsonArgumentsAndFixedPath() async throws {
        let file = Self.scratchFile("args")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try await Self.bridge("args", environment: ["STUB_ARGSFILE": file.path, "PATH": "/solo/yo"])
            .run(.status, as: Status.self)
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines == ["--json status", CLIBridge.fixedPath])
    }

    @Test func childEnvironmentIsAnExplicitAllowlist() async throws {
        let file = Self.scratchFile("env")
        defer { try? FileManager.default.removeItem(at: file) }
        let parent = [
            "STUB_ARGSFILE": file.path, "HOME": "/casa", "LANG": "es_ES.UTF-8", "PATH": "/solo/yo",
            "SECRET_TOKEN": "no-debe-llegar", "DYLD_INSERT_LIBRARIES": "/x.dylib", "XDG_DATA_HOME": "/datos",
        ]
        _ = try await Self.bridge("env", environment: parent).run(.status, as: Status.self)
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        let child = Dictionary(
            uniqueKeysWithValues: lines.compactMap { line -> (String, String)? in
                guard let eq = line.firstIndex(of: "=") else { return nil }
                return (String(line[..<eq]), String(line[line.index(after: eq)...]))
            })
        #expect(child["HOME"] == "/casa")
        #expect(child["LANG"] == "es_ES.UTF-8")
        #expect(child["XDG_DATA_HOME"] == "/datos")
        #expect(child["PATH"] == CLIBridge.fixedPath)
        #expect(child["SECRET_TOKEN"] == nil)
        #expect(child["DYLD_INSERT_LIBRARIES"] == nil)
    }

    @Test func missingBinaryListsWhatWasSearched() async {
        let bridge = CLIBridge(
            locator: Locator(
                environment: ["CREWDECK_BIN": "/no/existe/crewdeck"], bundleHelper: nil,
                home: URL(fileURLWithPath: "/home/nadie")),
            environment: [:])
        await #expect(
            throws: BridgeError.binaryNotFound(searched: ["/no/existe/crewdeck", "/home/nadie/.local/bin/crewdeck"])
        ) {
            _ = try await bridge.run(.status, as: Status.self)
        }
    }

    @Test func commandsMatchTheContract() {
        #expect(Command.status.arguments == ["--json", "status"])
        #expect(Command.analyze(path: nil).arguments == ["--json", "analyze"])
        #expect(Command.analyze(path: "/tmp/x").arguments == ["--json", "analyze", "/tmp/x"])
        #expect(Command.analyze(path: "-raro").arguments == ["--json", "analyze", "./-raro"])
        #expect(Command.clean(apply: true).arguments == ["--json", "clean", "--apply"])
        #expect(Command.optimize(apply: false).arguments == ["--json", "optimize"])
        #expect(Command.coreStatus(offline: true).arguments == ["--json", "core", "status", "--offline"])
        #expect(Command.doctor.arguments == ["--json", "doctor"])
        #expect(Command.clean(apply: true).isDestructive && Command.optimize(apply: true).isDestructive)
        #expect(!Command.clean(apply: false).isDestructive && !Command.software.isDestructive)
        #expect(Command.clean(apply: false).watchdog == .seconds(1260))
        // Con diálogo de contraseña, el vigilante espera más que él: si no, correría tras darlo por fallido.
        #expect(Command.clean(apply: true, admin: ["system"]).watchdog == .seconds(2190))
        #expect(Command.optimize(apply: true, admin: ["spotlight_index_optimize"]).watchdog == .seconds(1590))
        #expect(Command.status.watchdog == .seconds(90))
        #expect(Command.analyze(path: nil).watchdog == .seconds(660))
    }

    // MARK: ayudas

    private func expectCLI(_ stub: String, _ command: Command, kind: String, code: Int32) async {
        await #expect {
            _ = try await Self.bridge(stub).run(command, as: ActionReport.self)
        } throws: { error in
            guard case .cli(let k, let message, let c)? = error as? BridgeError else { return false }
            return k == kind && c == code && !message.isEmpty
        }
    }

    /// El stub ya escribió su `pid` (espera acotada a 5 s) y después deja de existir en menos de 5 s.
    /// Sin dormir fijo: reintenta con pausas cortas. El vigilante del test es de 3 s para que el
    /// arranque en frío (primer `exec` del script, carga alta) no lo dispare antes de que el stub viva.
    private func expectDead(_ pidFile: URL) async throws {
        var text = ""
        for _ in 0..<100 {
            text = (try? String(contentsOf: pidFile, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let pid = try #require(pid_t(text), "el stub no llegó a escribir su pid")
        for _ in 0..<100 {
            if kill(pid, 0) != 0 { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("el proceso \(pid) sigue vivo")
    }
}
