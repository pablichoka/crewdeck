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
    private func inspect(_ url: URL) throws -> (width: Int, height: Int, colors: Set<UInt32>, semi: Int) {
        let rep = try #require(NSBitmapImageRep(data: try Data(contentsOf: url)), "\(url.lastPathComponent)")
        var colors = Set<UInt32>()
        var semi = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                let c = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let a = Int((c.alphaComponent * 255).rounded())
                if a != 0 && a != 255 { semi += 1 }
                if a == 255 {
                    let r = UInt32((c.redComponent * 255).rounded())
                    let g = UInt32((c.greenComponent * 255).rounded())
                    let b = UInt32((c.blueComponent * 255).rounded())
                    colors.insert(r << 16 | g << 8 | b)
                }
            }
        }
        return (rep.pixelsWide, rep.pixelsHigh, colors, semi)
    }

    @Test func fiveMonigotesArePixelArtSprites() throws {
        for route in Route.helpers {
            for frame in [1, 2] {
                for (suffix, scale) in [("", 1), ("@4x", 4), ("@8x", 8)] {
                    let info = try inspect(Monigote.url(id: route.rawValue, frame: frame, scale: suffix))
                    #expect(info.width == 32 * scale && info.height == 32 * scale, "\(route) \(frame) \(suffix)")
                    #expect(info.semi == 0, "\(route) \(frame) \(suffix): píxeles semitransparentes")
                    #expect(info.colors.count >= 3 && info.colors.count <= 8, "\(route) \(frame): \(info.colors.count) colores")
                }
            }
            #expect(Monigote.image(id: route.rawValue) != nil && Monigote.image(id: route.rawValue, frame: 2) != nil)
            #expect(Monigote(route: route, size: 44) != nil)
        }
        #expect(Monigote(route: .home, size: 44) == nil && Monigote(route: .diagnostico, size: 44) == nil)
    }

    @Test func monigoteDrawnSizeIsAnIntegerStepOfTheGrid() {
        // Retina (2x): pasos de 16 pt (32 píxeles de pantalla, un píxel de pantalla por píxel de sprite).
        #expect(Monigote.drawnSize(for: 44, scale: 2) == 32 && Monigote.drawnSize(for: 52, scale: 2) == 48)
        #expect(Monigote.drawnSize(for: 112, scale: 2) == 112 && Monigote.drawnSize(for: 8, scale: 2) == 16)
        // 1x: un píxel del sprite es un píxel de pantalla, así que los pasos son de 32 pt.
        #expect(Monigote.drawnSize(for: 44, scale: 1) == 32 && Monigote.drawnSize(for: 52, scale: 1) == 32)
        #expect(Monigote.drawnSize(for: 112, scale: 1) == 96 && Monigote.drawnSize(for: 8, scale: 1) == 32)
        for scale: CGFloat in [1, 2] {
            for size in stride(from: CGFloat(8), through: 120, by: 1) {
                let drawn = Monigote.drawnSize(for: size, scale: scale)
                let pixels = drawn * scale
                #expect(drawn == drawn.rounded() && pixels.truncatingRemainder(dividingBy: Monigote.grid) == 0, "\(size)@\(scale)x")
            }
        }
    }

    @Test func appIconIsPixelArtAt1024() throws {
        let info = try inspect(AppIconView.url())
        #expect(info.width == 1024 && info.height == 1024 && info.semi == 0 && info.colors.count <= 8)
        let renderer = ImageRenderer(content: AppIconView())
        renderer.scale = 1
        #expect(try #require(renderer.nsImage).size == CGSize(width: 1024, height: 1024))
        let icns = try Data(contentsOf: AppIconView.url().deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))
        #expect(icns.prefix(4) == Data("icns".utf8))
    }
}
