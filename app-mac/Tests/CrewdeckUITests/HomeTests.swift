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
    /// Colores distintos y píxeles semitransparentes de un PNG, y su tamaño.
    @Test func everySectionHasItsStickerFigure() {
        for route in Route.allCases where route != .home {
            #expect(Monigote.image(id: route.rawValue) != nil, "\(route.rawValue)")
        }
        for route in Route.helpers { #expect(Monigote(route: route, size: 44) != nil) }
        #expect(Monigote(route: .home, size: 44) == nil && Monigote(route: .diagnostico, size: 44) == nil)
    }

    /// El icono es la pegatina de la gorra: PNG 1024 con esquinas transparentes, `.icns` con las 10 tallas y la vista renderiza.
    @Test func appIconIsAStickerWithTransparentMargin() throws {
        let rep = try #require(NSBitmapImageRep(data: try Data(contentsOf: AppIconView.url())))
        #expect(rep.pixelsWide == 1024 && rep.pixelsHigh == 1024 && rep.hasAlpha)
        func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? -1 }
        for (x, y) in [(0, 0), (1023, 0), (0, 1023), (1023, 1023), (30, 30), (993, 993)] {
            #expect(alpha(x, y) == 0, "esquina (\(x),\(y)) no transparente")
        }
        #expect(alpha(512, 140) == 1 && alpha(140, 512) == 1)

        let renderer = ImageRenderer(content: AppIconView())
        renderer.scale = 1
        #expect(try #require(renderer.nsImage).size == CGSize(width: 1024, height: 1024))
        let small = ImageRenderer(content: AppIconView(size: 32))
        small.scale = 2
        #expect(try #require(small.nsImage).size == CGSize(width: 32, height: 32))

        let icns = try Data(contentsOf: AppIconView.url().deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))
        #expect(icns.prefix(4) == Data("icns".utf8))
        var tags = Set<String>()
        var offset = 8
        while offset + 8 <= icns.count {
            let length = icns[offset + 4..<offset + 8].reduce(0) { $0 << 8 | Int($1) }
            tags.insert(String(decoding: icns[offset..<offset + 4], as: UTF8.self))
            offset += max(length, 8)
        }
        // 16, 16@2x(32), 32, 32@2x(64), 128, 128@2x, 256, 256@2x, 512, 512@2x(1024); iconutil añade un chunk «info».
        let sizes: Set<String> = ["ic04", "ic05", "ic07", "ic08", "ic09", "ic10", "ic11", "ic12", "ic13", "ic14"]
        #expect(tags.isSuperset(of: sizes), "\(tags.sorted())")
    }
}
