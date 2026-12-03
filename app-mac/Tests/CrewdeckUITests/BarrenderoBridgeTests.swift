import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

/// El Barrendero con el `CLIBridge` real contra el stub: el candado global se libera siempre (B1 de C6).
@Suite @MainActor struct BarrenderoBridgeTests {
    private func model(applyExit: Int, lock: DestructiveLock) -> BarrenderoModel {
        let stub = FixtureRunner.fixturesRoot().deletingLastPathComponent()
            .appendingPathComponent("stubs/destructive.sh").path
        let env = ["CREWDECK_BIN": stub, "STUB_APPLY_EXIT": "\(applyExit)"]
        let bridge = CLIBridge(
            locator: Locator(environment: env, bundleHelper: nil, home: URL(fileURLWithPath: "/nonexistent")),
            environment: env)
        return BarrenderoModel(runner: bridge, lock: lock)
    }

    @Test(arguments: [0, 1, 3]) func applyThroughTheBridgeAlwaysReleasesTheLock(applyExit: Int) async {
        let lock = DestructiveLock()
        let model = model(applyExit: applyExit, lock: lock)
        await model.refresh()
        #expect(model.flow.phase == .previewed)
        model.flow.requestApply()
        await model.flow.confirmApply()
        #expect(!lock.isBusy)
        #expect(applyExit == 1 ? model.flow.error != nil : model.flow.report != nil)
    }
}
