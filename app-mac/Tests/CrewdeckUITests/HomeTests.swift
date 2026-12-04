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

    /// U6: el icono es una «C» vectorial de cristal: PNG 1024 con esquinas transparentes, bordes suaves (sin la
    /// rejilla del pixel art), sin los colores de los cuatro puntos antiguos, `.icns` con las 10 tallas y la vista renderiza.
    @Test func appIconIsVectorGlassWithoutDots() throws {
        let rep = try #require(NSBitmapImageRep(data: try Data(contentsOf: AppIconView.url())))
        #expect(rep.pixelsWide == 1024 && rep.pixelsHigh == 1024 && rep.hasAlpha)
        func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? -1 }
        for (x, y) in [(0, 0), (1023, 0), (0, 1023), (1023, 1023), (30, 30), (993, 993)] {
            #expect(alpha(x, y) == 0, "esquina (\(x),\(y)) no transparente")
        }
        #expect(alpha(512, 140) == 1 && alpha(140, 512) == 1)
        let dots: [(String, (Int, Int, Int))] = [("cian", (0, 229, 255)), ("magenta", (255, 43, 214)),
                                                  ("ámbar", (255, 176, 0)), ("violeta", (178, 102, 255))]
        var found: [String: Int] = [:]
        var distinct = Set<UInt32>()
        for y in stride(from: 0, to: 1024, by: 4) {
            for x in stride(from: 0, to: 1024, by: 4) {
                let c = try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                guard c.alphaComponent > 0.98 else { continue }
                let (r, g, b) = (Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
                distinct.insert(UInt32(r << 16 | g << 8 | b))
                for (name, d) in dots where abs(r - d.0) + abs(g - d.1) + abs(b - d.2) < 60 { found[name, default: 0] += 1 }
            }
        }
        #expect(found.isEmpty, "colores de los puntos antiguos: \(found)")
        // Degradados y brillos continuos: el pixel art tenía ≤ 8 colores.
        #expect(distinct.count > 2000, "solo \(distinct.count) colores: no parece cristal con degradados")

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
