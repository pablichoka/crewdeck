import CrewdeckFixtures
import CrewdeckKit
import Foundation
import SwiftUI
import Testing

@testable import CrewdeckUI

@Suite @MainActor struct ShellTests {
    @Test func routesHaveDistinctShortcutsAndFiveHelpers() {
        #expect(Route.allCases.count == 7)
        #expect(Route.helpers.count == 5)
        let keys = Route.allCases.map { String($0.shortcut.character) }
        #expect(Set(keys).count == keys.count)
        #expect(Route.home.shortcutLabel == "⌘0" && Route.mecanico.shortcutLabel == "⌘5")
        #expect(Route.diagnostico.shortcutLabel == "⌘D")
    }

    @Test func fontsRegisterFromTheResourcesFolder() {
        #expect(Fonts.register() == 3)
        let license = Fonts.resourcesDirectory().appendingPathComponent("Fonts/OFL-ChakraPetch.txt")
        #expect(FileManager.default.fileExists(atPath: license.path))
    }

    @Test func screensAreBuiltWithTheirFixedInitializers() {
        let models = ScreenModels(runner: FixtureRunner(platform: "macos"))
        _ = HomeScreen(model: models.home)
        _ = MedicoScreen(model: models.medico)
        _ = CartografoScreen(model: models.cartografo)
        _ = BarrenderoScreen(model: models.barrendero)
        _ = MayordomoScreen(model: models.mayordomo)
        _ = MecanicoScreen(model: models.mecanico)
        _ = DiagnosticoScreen(model: models.diagnostico)
        _ = OnboardingSheet(model: models.onboarding)
        for route in Route.allCases { _ = RouteContent(route: route, models: models) }
    }

    @Test func progressClock() {
        #expect(ProgressPanel.clock(0) == "00:00")
        #expect(ProgressPanel.clock(134) == "02:14")
        #expect(ProgressPanel.clock(-3) == "00:00")
    }
}
