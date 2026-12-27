import Foundation
import Testing

@testable import CrewdeckKit

@MainActor @Suite struct AdminTaskTests {
    /// Lee una vista previa con la sección de sistema ofrecida y apunta lo que se ejecuta.
    private final class Runner: CrewdeckRunning, @unchecked Sendable {
        var commands: [Command] = []

        func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
            commands.append(command)
            let mode = command.isDestructive ? "applied" : "preview"
            let json = """
                {"schema_version":1,"kind":"clean","data":{"mode":"\(mode)","needs_privileges":true,"total_bytes":5,
                "items":[{"id":"system","label":"System","bytes":5,"count":null,"needs_privileges":true,
                "status":"pending","detail":null}]}}
                """
            return try ResponseDecoder.decode(stdout: Data(json.utf8), exitCode: 0, command: command, as: type)
        }

        func cancel(_ command: Command) async {}
    }

    @Test func theAdminTaskIsListedAndSentOnlyAfterConfirming() async {
        let runner = Runner()
        let flow = DestructiveFlow(helper: .clean, runner: runner, lock: DestructiveLock())
        await flow.loadPreview()
        #expect(flow.canApply)
        #expect(flow.summary?.rows.map(\.detail) == [ActionDetail.asksPasswordText])
        #expect(flow.summary?.skipped.isEmpty == true)
        flow.requestApply()
        await flow.confirmApply()
        #expect(runner.commands.last == .clean(apply: true, admin: ["system"]))
        #expect(
            runner.commands.last?.arguments == ["--json", "clean", "--apply", "--admin", "system"])
    }
}
