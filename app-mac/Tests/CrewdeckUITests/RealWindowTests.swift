import AppKit
import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

/// C10: el armazón en la ventana REAL (`AppShell` en una `NSWindow` titulada, no una ventana suelta),
/// medido en píxeles de la captura fuera de pantalla frente a la geometría de los semáforos.
@Suite(.serialized) @MainActor struct RealWindowTests {
    let sidebarW = Double(Sidebar.width)

    struct Shot {
        let rep: NSBitmapImageRep
        let scale: Double
        let lightsBottom: Double  // pt desde arriba: borde inferior de los semáforos
        let barBottom: Double  // pt desde arriba: borde inferior de la barra de título
        let size: CGSize

        func rgb(_ xPt: Double, _ yPt: Double) -> (r: Double, g: Double, b: Double) {
            let c = rep.colorAt(x: Int(xPt * scale), y: Int(yPt * scale))?.usingColorSpace(.sRGB) ?? .clear
            return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
        }

        /// Píxeles de la región (pt) que cumplen `predicate`: posición y color.
        func pixels(x: ClosedRange<Double>, y: ClosedRange<Double>, where predicate: ((r: Double, g: Double, b: Double)) -> Bool)
            -> [(y: Double, c: (r: Double, g: Double, b: Double))]
        {
            var found: [(Double, (r: Double, g: Double, b: Double))] = []
            for py in stride(from: y.lowerBound, through: y.upperBound, by: 0.5) {
                for px in stride(from: x.lowerBound, through: x.upperBound, by: 0.5) {
                    let c = rgb(px, py)
                    if predicate(c) { found.append((py, c)) }
                }
            }
            return found
        }
    }

    static func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    static func isAmber(_ c: (r: Double, g: Double, b: Double)) -> Bool { c.r > 0.6 && c.g > 0.4 && c.b < 0.25 }
    static func isGreen(_ c: (r: Double, g: Double, b: Double)) -> Bool { c.g > 0.6 && c.r < 0.45 && c.b < 0.35 }

    func shot(_ route: Route) async throws -> Shot {
        _ = NSApplication.shared
        Fonts.register()
        let models = ScreenModels(runner: FixtureRunner(platform: "macos", overrides: [.software: "software-real"]))
        await models.mayordomo.refresh()
        let real = RealWindow(models: models, route: route)
        defer { real.close() }
        await real.settle()
        let rep = try #require(real.bitmap())
        let window = real.window
        let height = window.frame.height
        let button = try #require(window.standardWindowButton(.closeButton))
        let lights = button.convert(button.bounds, to: nil)
        let layoutBar = height - window.contentLayoutRect.maxY
        return Shot(
            rep: rep, scale: Double(rep.pixelsWide) / window.frame.width,
            lightsBottom: height - lights.minY, barBottom: max(layoutBar, height - lights.minY), size: window.frame.size)
    }

    @Test func sidebarBrandAndFirstItemClearTheTrafficLights() async throws {
        let s = try await shot(.mayordomo)
        let sidebar = 4.0...(sidebarW - 4)
        // Nada verde (la marca CREWDECK) en la franja de los semáforos: no se solapan con el primer elemento.
        let clash = s.pixels(x: sidebar, y: 0...(s.lightsBottom - 1), where: Self.isGreen)
        #expect(clash.count == 0, "marca de la barra lateral bajo los semáforos")
        // La marca existe, entera, por debajo de ellos.
        let brand = s.pixels(x: sidebar, y: s.lightsBottom...(s.lightsBottom + 40), where: Self.isGreen)
        #expect(brand.count > 40, "la marca CREWDECK no se ve bajo los semáforos")
        // «Inicio» (blanco) y los demás elementos se ven, y el seleccionado de Mayordomo tiene borde ámbar.
        let white = s.pixels(x: 20...100, y: s.lightsBottom...(s.lightsBottom + 140), where: { $0.r > 0.8 && $0.g > 0.8 && $0.b > 0.8 })
        #expect(white.count > 80, "«Inicio» no se ve en la barra lateral")
        let selected = s.pixels(x: 10...(sidebarW - 10), y: (s.lightsBottom + 140)...(s.lightsBottom + 400), where: Self.isAmber)
        #expect(selected.count > 20, "el elemento seleccionado no se distingue")
    }

    @Test func mayordomoHeaderSitsBelowTheTitleBarWithContrast() async throws {
        let s = try await shot(.mayordomo)
        let detail = (sidebarW + 20)...(Double(s.size.width) - 20)
        // Ni una sola pieza de la cabecera dentro de la barra de título.
        let hidden = s.pixels(x: detail, y: 0...(s.barBottom - 1), where: { Self.isAmber($0) })
        #expect(hidden.count == 0, "cabecera bajo la barra de título")
        // La cabecera arranca con su margen: justo bajo la barra no hay nada pintado (en la ventana rota la lista
        // empezaba pegada a la barra de título).
        let crowded = s.pixels(x: detail, y: s.barBottom...(s.barBottom + 12), where: { $0.r + $0.g + $0.b > 0.1 })
        #expect(crowded.count == 0, "contenido pegado a la barra de título")
        // El título ámbar existe justo debajo y contrasta con el fondo negro (WCAG ≥ 4,5).
        let title = s.pixels(x: detail, y: s.barBottom...(s.barBottom + 90), where: Self.isAmber)
        #expect(title.count > 150, "el título «Mayordomo» no se ve")
        let brightest = title.map { Self.luminance($0.c) }.max() ?? 0
        let bg = s.rgb(sidebarW + 8, s.barBottom + 8)
        #expect(bg.r + bg.g + bg.b < 0.02, "el fondo de la pantalla no es negro puro")
        #expect((brightest + 0.05) / (Self.luminance(bg) + 0.05) >= 4.5)
    }

    @Test func listLeavesAMarginAtTheWindowBottom() async throws {
        let s = try await shot(.mayordomo)
        // Franja de 16 pt sobre el borde inferior, bajo la lista: fondo negro puro de la pantalla.
        for x in stride(from: sidebarW + 40, to: Double(s.size.width) - 40, by: 97) {
            let c = s.rgb(x, Double(s.size.height) - 8)
            #expect(c.r + c.g + c.b < 0.02, "la lista llega al borde inferior de la ventana")
        }
    }
}
