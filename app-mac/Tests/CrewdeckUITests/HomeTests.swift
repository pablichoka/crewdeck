import AppKit
import CrewdeckFixtures
import CrewdeckKit
import Foundation
import SwiftUI
import Testing

@testable import CrewdeckUI

@Suite @MainActor struct HomeTests {
    private func home(
        _ access: DiskAccess = .granted, overrides: [Command: String] = [:], store: UserDefaults? = nil
    ) -> HomeModel {
        let name = "crewdeck.tests.\(UUID().uuidString)"
        let defaults = store ?? UserDefaults(suiteName: name)!
        let runner = FixtureRunner(platform: "macos", overrides: overrides)
        let onboarding = OnboardingModel(
            runner: runner, detector: FakeDiskDetector(result: access), defaults: defaults, openURL: { _ in })
        return HomeModel(runner: runner, onboarding: onboarding)
    }

    @Test func moleLineWhenMissingAndWhenInstalled() async {
        let missing = home()
        #expect(missing.moleLine == nil)
        await missing.refresh()
        #expect(missing.moleLine == "Mole sin instalar: crewdeck core update --from <carpeta>")
        #expect(!missing.moleReady)

        let installed = home(overrides: [.coreStatus(offline: true): "manual-core-status-installed"])
        await installed.refresh()
        #expect(installed.moleLine == "Mole 1.75.0 instalado" && installed.moleReady)
    }

    @Test func homeOnlyAsksForTheOfflineCoreStatus() async {
        let runner = ScriptedRunner()
        let model = HomeModel(runner: runner)
        await model.refresh()
        #expect(runner.count == 1)
    }

    @Test func cardsNavigateThroughTheShellCallback() {
        let model = home()
        var opened: [Route] = []
        model.open(.medico)  // sin conectar no hace nada
        model.onNavigate = { opened.append($0) }
        model.open(.barrendero)
        #expect(opened == [.barrendero])
    }

    @Test func startShowsTheGuideOnTheFirstRunOnlyAndChecksTheDisk() async {
        let store = UserDefaults(suiteName: "crewdeck.tests.\(UUID().uuidString)")!
        let first = home(.denied, store: store)
        await first.start()
        #expect(first.showOnboarding && first.onboarding.needsAccessBanner)
        first.onboarding.finish()
        let second = home(.granted, store: store)
        await second.start()
        #expect(!second.showOnboarding && !second.onboarding.needsAccessBanner)
    }

    @Test func fiveHelperCardsWithTheirCommand() {
        #expect(Route.helpers.count == 5)
        #expect(Route.helpers.compactMap(\.command) == ["status", "analyze", "clean", "software", "optimize"])
    }
}

@Suite @MainActor struct HomeIdentityTests {
    @Test func fiveMonigotesAreSingleStrokeSVGs() throws {
        for route in Route.helpers {
            let url = Monigote.url(id: route.rawValue)
            let svg = try String(contentsOf: url, encoding: .utf8)
            #expect(svg.contains("viewBox=\"0 0 120 120\""), "\(route)")
            #expect(svg.contains("stroke=\"currentColor\"") && svg.contains("stroke-width=\"4\""))
            #expect(svg.contains("fill=\"none\"") && !svg.contains("<filter"))
            let image = Monigote.image(id: route.rawValue)
            #expect(image?.isTemplate == true, "\(route)")
            #expect(Monigote(route: route, size: 44) != nil)
        }
        #expect(Monigote(route: .home, size: 44) == nil && Monigote(route: .diagnostico, size: 44) == nil)
    }

    @Test func appIconRendersAt1024() throws {
        let renderer = ImageRenderer(content: AppIconView())
        renderer.scale = 1
        let image = try #require(renderer.nsImage)
        #expect(image.size == CGSize(width: 1024, height: 1024))
        #expect(AppIconView.dots.count == 5)
        #expect(AppIconView.dots.map(\.color) == [Theme.green, Theme.cyan, Theme.magenta, Theme.amber, Theme.violet])
    }
}
