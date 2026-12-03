import CrewdeckFixtures
import CrewdeckKit
import Testing

@testable import CrewdeckUI

@Suite @MainActor struct MayordomoSnapshotTests {
    @Test func rendersListAndForcedHover() async throws {
        let model = MayordomoModel(runner: FixtureRunner(platform: "macos"))
        await model.refresh()
        model.staticRender = true
        _ = try writeSnapshot(MayordomoScreen(model: model), to: "mayordomo.png")
        model.forcedHoverID = model.visible.dropFirst(2).first?.id
        _ = try writeSnapshot(MayordomoScreen(model: model), to: "mayordomo-hover.png")
    }
}
