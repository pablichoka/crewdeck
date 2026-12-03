import CrewdeckKit
import Foundation
import Testing

/// `CLIBridge` con salidas instantáneas en paralelo (C5b) y el camino `clean`/`optimize --apply`.
@Suite struct BridgeStressTests {
    /// Ejecuta `work` y devuelve `false` si no termina en `seconds` (un hilo bloqueado no se puede cancelar).
    static func finishes(within seconds: Double, _ work: @escaping @Sendable () async -> Void) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = Once(continuation)
            Task {
                await work()
                once.resume(true)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { once.resume(false) }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
        func resume(_ value: Bool) {
            let c = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
                defer { continuation = nil }
                return continuation
            }
            c?.resume(returning: value)
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func add() { lock.withLock { n += 1 } }
        var value: Int { lock.withLock { n } }
    }

    @Test func instantExitsInParallelNeverHang() async {
        let bridge = BridgeTests.bridge("exit0")
        let failures = Counter()
        let done = await Self.finishes(within: 90) {
            await withTaskGroup(of: Void.self) { group in
                var running = 0
                for _ in 0..<200 {
                    if running >= 16 {
                        await group.next()
                        running -= 1
                    }
                    running += 1
                    group.addTask {
                        do {
                            let outcome = try await bridge.run(.status, as: Status.self)
                            if outcome.exitCode != 0 { failures.add() }
                        } catch { failures.add() }
                    }
                }
                await group.waitForAll()
            }
        }
        #expect(done, "200 salidas instantáneas no terminaron en 90 s (cuelgue)")
        #expect(failures.value == 0)
    }

    @Test func cleanApplyThroughTheBridge() async throws {
        let args = BridgeTests.scratchFile("args-clean")
        defer { try? FileManager.default.removeItem(at: args) }
        let bridge = BridgeTests.bridge("destructive", environment: ["STUB_ARGSFILE": args.path])
        let outcome = try await bridge.run(.clean(apply: true), as: ActionReport.self)
        #expect(outcome.exitCode == 0)
        #expect(outcome.data.items.contains { $0.status == .done })
        #expect(outcome.data.items.contains { $0.status == .failed })
        let text = try String(contentsOf: args, encoding: .utf8)
        #expect(text.trimmingCharacters(in: .whitespacesAndNewlines) == "--json clean --apply")
    }

    @Test func optimizeApplyThroughTheBridge() async throws {
        let args = BridgeTests.scratchFile("args-optimize")
        defer { try? FileManager.default.removeItem(at: args) }
        let bridge = BridgeTests.bridge("destructive", environment: ["STUB_ARGSFILE": args.path])
        let outcome = try await bridge.run(.optimize(apply: true), as: ActionReport.self)
        #expect(outcome.exitCode == 0)
        #expect(outcome.data.items.contains { $0.status == .done })
        let text = try String(contentsOf: args, encoding: .utf8)
        #expect(text.trimmingCharacters(in: .whitespacesAndNewlines) == "--json optimize --apply")
    }

    @Test func applyBackendFailedThroughTheBridge() async {
        let bridge = BridgeTests.bridge("destructive", environment: ["STUB_APPLY_EXIT": "1"])
        await #expect {
            _ = try await bridge.run(.clean(apply: true), as: ActionReport.self)
        } throws: { error in
            guard case .cli(let kind, _, let code)? = error as? BridgeError else { return false }
            return kind == "backend_failed" && code == 1
        }
    }

    @Test func cancelingAPreviewThroughTheBridge() async throws {
        let pidFile = BridgeTests.scratchFile("pid-preview")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let bridge = BridgeTests.bridge("sleep", environment: ["STUB_PIDFILE": pidFile.path])
        let task = Task { try await bridge.run(.clean(apply: false), as: ActionReport.self) }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: pidFile.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        await bridge.cancel(.clean(apply: false))
        await #expect(throws: BridgeError.cancelled) { _ = try await task.value }
    }

    /// D1: `crewdeck` sale ya, pero un nieto mantiene las tuberías abiertas; el vigilante tiene que cerrar la espera.
    @Test func watchdogFreesRunWhenAGrandchildHoldsThePipes() async throws {
        let pidFile = BridgeTests.scratchFile("pid-grandchild")
        defer { try? FileManager.default.removeItem(at: pidFile) }
        let bridge = BridgeTests.bridge("holdpipe", environment: ["STUB_PIDFILE": pidFile.path], watchdog: .seconds(1))
        let threw = Counter()
        let done = await Self.finishes(within: 20) {
            do { _ = try await bridge.run(.status, as: Status.self) } catch BridgeError.watchdogTimeout { threw.add() } catch {}
        }
        if let text = try? String(contentsOf: pidFile, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            kill(pid, SIGKILL)
        }
        #expect(done, "el vigilante no liberó la espera con las tuberías abiertas")
        #expect(threw.value == 1)
    }

    @Test func applyNeedingPrivilegesThroughTheBridge() async throws {
        let bridge = BridgeTests.bridge("destructive", environment: ["STUB_APPLY_EXIT": "3"])
        let outcome = try await bridge.run(.optimize(apply: true), as: ActionReport.self)
        #expect(outcome.exitCode == 3)
        #expect(outcome.data.items.allSatisfy { $0.status == .skipped })
    }
}
