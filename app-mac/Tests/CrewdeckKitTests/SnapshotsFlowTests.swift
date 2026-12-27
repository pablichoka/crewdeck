import CrewdeckFixtures
import Testing

@testable import CrewdeckKit

@MainActor @Suite struct SnapshotsFlowTests {
    @Test func nothingIsDeletedWithoutConfirming() async {
        let flow = SnapshotsFlow(runner: FixtureRunner(), lock: DestructiveLock())
        await flow.confirm()
        #expect(flow.notice == nil)
        await flow.begin()
        #expect(flow.phase == .confirming)
        #expect(flow.summary?.rows.map(\.title) == ["17/12/2026 · 11:31", "17/12/2026 · 15:10"])
        flow.dismiss()
        #expect(flow.phase == .idle && flow.summary == nil && flow.notice == nil)
    }

    @Test func confirmingDeletesAndReportsWhatIsFree() async {
        let lock = DestructiveLock()
        let flow = SnapshotsFlow(runner: FixtureRunner(), lock: lock)
        await flow.begin()
        await flow.confirm()
        #expect(flow.phase == .idle && !lock.isBusy)
        #expect(flow.notice?.message.hasPrefix("2 instantáneas borradas") == true)
    }

    @Test func aBusyLockStopsTheDeletion() async {
        let lock = DestructiveLock()
        #expect(lock.acquire("Barrendero"))
        let flow = SnapshotsFlow(runner: FixtureRunner(), lock: lock)
        await flow.begin()
        await flow.confirm()
        #expect(flow.notice?.message.contains("Barrendero") == true)
    }

    @Test func theCommandsCarryThePhraseOnlyWhenDeleting() {
        #expect(Command.snapshots(delete: []).arguments == ["--json", "snapshots"])
        #expect(!Command.snapshots(delete: []).isDestructive)
        #expect(
            Command.snapshots(delete: ["2026-12-17-113107"]).arguments
                == ["--json", "snapshots", "2026-12-17-113107", "--apply", "--confirm", "BORRAR"])
    }
}
