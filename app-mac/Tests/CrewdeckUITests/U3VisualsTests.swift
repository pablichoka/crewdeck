import AppKit
import CrewdeckFixtures
import CrewdeckKit
import SwiftUI
import Testing

@testable import CrewdeckUI

/// U3: barra de progreso, monigotes de cabecera y de la barra lateral, tamaño de ventana.
@Suite @MainActor struct U3VisualsTests {
    // MARK: Barra indeterminada

    @Test func barSweepsOutCompletelyBeforeReentering() {
        let track: CGFloat = 400
        let length = track * IndeterminateBar.segmentFraction
        // t = 0: el tramo está justo fuera por la izquierda (invisible), sin tocar la pista.
        let start = IndeterminateBar.segment(phase: 0, track: track)
        #expect(start.end == 0 && start.start == -length)
        // Mitad del recorrido: dentro de la pista y centrado.
        let mid = IndeterminateBar.segment(phase: (1 - IndeterminateBar.restFraction) / 2, track: track)
        #expect(abs((mid.start + mid.end) / 2 - track / 2) < 0.001)
        // Fin del recorrido: salió del todo por la derecha y ahí espera (pista vacía) hasta el final del ciclo.
        for phase in stride(from: 1 - IndeterminateBar.restFraction, to: 1.0, by: 0.01) {
            #expect(IndeterminateBar.segment(phase: phase, track: track).start >= track - 0.001, "fase \(phase)")
        }
        // Reentrada: la fase vuelve a 0 y el tramo está fuera por la izquierda; nunca salta ni rebota.
        #expect(IndeterminateBar.segment(phase: 0, track: track) == IndeterminateBar.segment(phase: 0, track: track))
        var previous = -CGFloat.infinity
        for i in 0...100 {
            let s = IndeterminateBar.segment(phase: Double(i) / 100, track: track).start
            #expect(s >= previous, "el tramo solo avanza hacia la derecha")
            previous = s
        }
    }

    @Test func phaseWrapsEachPeriodAndStaysInRange() {
        let p = IndeterminateBar.period
        #expect(IndeterminateBar.phase(at: 0) == 0)
        #expect(abs(IndeterminateBar.phase(at: p / 2) - 0.5) < 1e-9)
        #expect(abs(IndeterminateBar.phase(at: 10 * p + 0.25 * p) - 0.25) < 1e-6)
        #expect((0..<1).contains(IndeterminateBar.phase(at: -0.3)))
    }

    @Test func reducedMotionBlinkStaysVisibleAndSoft() {
        for i in 0..<48 {
            let opacity = IndeterminateBar.reducedMotionOpacity(at: Double(i) * 0.1)
            #expect(opacity >= 0.34 && opacity <= 1.0)
        }
    }

    // MARK: Monigotes

    private static let spriteRoutes = Route.allCases.filter { $0 != .home }

    private func renderRoute(_ route: Route, models: ScreenModels) -> NSBitmapImageRep? {
        let renderer = ImageRenderer(
            content: RouteContent(route: route, models: models).frame(width: 979, height: 780).preferredColorScheme(.dark))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)
    }

    /// Fracción de píxeles opacos del sprite cuyo color aparece en `rep` en la caja `origin` (pt) de lado `size`.
    /// Compara componentes crudos (el volcado de `ImageRenderer` no tiene por qué ir en sRGB) y admite hasta
    /// 4 píxeles de desfase (el renderizador desplaza el sprite un píxel de sprite respecto al borde del marco).
    private func spriteMatch(_ id: String, in rep: NSBitmapImageRep, origin: CGFloat, size: CGFloat) throws -> Double {
        let sprite = try #require(NSBitmapImageRep(data: Data(contentsOf: Monigote.url(id: id))))
        let cell = size * 2 / Monigote.grid  // píxeles de pantalla por píxel del sprite (escala 2)
        var best = 0.0
        var want = [Int](repeating: 0, count: 5)
        var got = [Int](repeating: 0, count: 5)
        for dy in -4...4 {
            for dx in -4...4 {
                var opaque = 0
                var matched = 0
                for y in 0..<32 {
                    for x in 0..<32 {
                        sprite.getPixel(&want, atX: x, y: y)
                        guard want[3] == 255 else { continue }
                        opaque += 1
                        var hit = false
                        for sy in -1...1 where !hit {
                            for sx in -1...1 where !hit {
                                rep.getPixel(
                                    &got, atX: Int(origin * 2 + (CGFloat(x) + 0.5) * cell) + dx + sx,
                                    y: Int(origin * 2 + (CGFloat(y) + 0.5) * cell) + dy + sy)
                                hit = (0..<3).allSatisfy { abs(got[$0] - want[$0]) <= 12 }
                            }
                        }
                        if hit { matched += 1 }
                    }
                }
                best = max(best, opaque == 0 ? 0 : Double(matched) / Double(opaque))
            }
        }
        return best
    }

    @Test func everyHelperHeaderShowsItsMonigoteAtTheSamePlace() async throws {
        _ = Fonts.register()
        let models = ScreenModels(runner: FixtureRunner(platform: "macos"))
        await models.medico.refresh()
        await models.mayordomo.refresh()
        await models.diagnostico.refresh()
        SnapshotMode.isActive = true
        defer { SnapshotMode.isActive = false }
        #expect(Monigote.drawnSize(for: Monigote.headerSize, scale: 2) == Monigote.headerSize)
        #expect(Monigote.drawnSize(for: Monigote.headerSize, scale: 1) <= Monigote.headerSize)
        for route in Self.spriteRoutes {
            let rep = try #require(renderRoute(route, models: models), "\(route)")
            if let dir = ProcessInfo.processInfo.environment["U3_DUMP"], let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("hdr-\(route.rawValue).png"))
            }
            let match = try spriteMatch(try #require(route.spriteID), in: rep, origin: 28, size: Monigote.headerSize)
            // Umbral 0,6: `ImageRenderer` mezcla los bordes del sprite; sin monigote la coincidencia es < 0,35 y con el
            // sprite de otro ayudante, < 0,5 (control negativo).
            #expect(match > 0.6, "\(route.rawValue): el monigote no está en la cabecera (coincide \(match))")
            let other = Self.spriteRoutes.first { $0 != route }!
            let control = try spriteMatch(try #require(other.spriteID), in: rep, origin: 28, size: Monigote.headerSize)
            #expect(control < match, "\(route.rawValue): el sprite de \(other.rawValue) coincide más (\(control) ≥ \(match))")
        }
    }

    @Test func everyRouteHasItsSpriteFiles() {
        for route in Route.allCases {
            // Inicio no tiene sprite: lleva el logo vectorial.
            guard let sprite = route.spriteID else { continue }
            #expect(Monigote.image(id: sprite) != nil, "\(route.rawValue)")
            for scale in ["", "@4x", "@8x"] {
                #expect(FileManager.default.fileExists(atPath: Monigote.url(id: sprite, scale: scale).path))
            }
        }
        #expect(Route.home.spriteID == nil && Route.diagnostico.spriteID == "diagnostico")
        #expect(Monigote.image(id: "diagnostico", frame: 2) != nil)
    }

    @Test func miniatureFitsTheSidebarRowOnTheGridAtBothScales() {
        #expect(Monigote.drawnSize(for: Monigote.miniatureSize, scale: 2) == Monigote.miniatureSize)
        #expect(Monigote.drawnSize(for: Monigote.miniatureSize, scale: 1) == Monigote.miniatureSize)
        #expect(Monigote.miniatureSize.truncatingRemainder(dividingBy: 16) == 0)
        #expect(Monigote.miniatureSize + 12 <= Sidebar.rowHeight)
    }

    // MARK: Tamaño de ventana

    /// Pantallas cuyo contenido normal debe verse sin desplazar. Agentes (bloques de configuración para copiar) y
    /// Diagnóstico (lista de comprobaciones) son páginas largas que desplazan por diseño: se miden y se excluyen.
    private static let mustFit: [Route] = [.home, .medico, .cartografo, .barrendero, .mayordomo, .mecanico]

    /// Lo que se garantiza: la ventana por defecto es `mín(deseado, visible)` y el tamaño deseado alcanza para el
    /// contenido más alto. Lo que NO se garantiza: sin desplazamiento en pantallas bajas (decisión en `docs/plan.md`).
    @Test func defaultWindowIsTheSmallerOfPreferredAndVisibleAndOnlyBigScreensAvoidScrolling() async throws {
        _ = Fonts.register()
        let models = ScreenModels(runner: FixtureRunner(platform: "macos"))
        await models.home.refresh()
        for _ in 0..<8 { await models.medico.refresh() }
        await models.barrendero.refresh()
        await models.mecanico.refresh()
        await models.mayordomo.refresh()
        models.mayordomo.staticRender = true  // 16 filas: la lista desplaza por diseño
        models.cartografo.homeDirectory = "/Users/user"
        models.cartografo.staticRender = true
        await models.cartografo.open("/Users/user/Downloads")
        SnapshotMode.natural = true
        defer { SnapshotMode.natural = false }
        var tallest: CGFloat = 0
        for route in Self.mustFit {
            let host = NSHostingView(
                rootView: RouteContent(route: route, models: models).frame(width: 979).fixedSize(horizontal: false, vertical: true))
            let natural = host.fittingSize.height
            tallest = max(tallest, natural)
            #expect(
                WindowSizing.preferred.height >= natural + WindowSizing.titlebarHeight,
                "\(route.rawValue): contenido natural \(natural) pt no cabe en \(WindowSizing.preferred.height)")
        }
        #expect(tallest > 900, "la medición ya no ve Médico (\(tallest))")

        // Portátil de 1440 × 900 (visible ≈ 1440 × 875): la ventana es mín(deseado, visible) y CABE en la pantalla...
        let laptop = CGSize(width: 1440, height: 875)
        let small = WindowSizing.defaultSize(visible: laptop)
        #expect(small == CGSize(width: WindowSizing.preferred.width, height: laptop.height))
        #expect(small.width <= laptop.width && small.height <= laptop.height)
        // ...pero NO evita el desplazamiento de Médico: el contenido necesita más que el área visible (se acepta).
        #expect(small.height < tallest + WindowSizing.titlebarHeight, "si esto falla, el portátil ya no desplaza: actualiza docs/plan.md")
        // Sin desplazamiento solo si el área visible ≥ contenido más alto + barra de título (≈ 1065 pt).
        let big = WindowSizing.defaultSize(visible: CGSize(width: 1728, height: 1079))
        #expect(big.height >= tallest + WindowSizing.titlebarHeight)
        #expect(big.width >= WindowSizing.minimum.width)
        let justShort = WindowSizing.defaultSize(visible: CGSize(width: 1728, height: tallest + WindowSizing.titlebarHeight - 1))
        #expect(justShort.height < tallest + WindowSizing.titlebarHeight)
    }

    @Test func defaultSizeNeverBelowMinimumNorAboveVisible() {
        let tiny = WindowSizing.defaultSize(visible: CGSize(width: 800, height: 500))
        #expect(tiny == WindowSizing.minimum)
        let huge = WindowSizing.defaultSize(visible: CGSize(width: 3000, height: 2000))
        #expect(huge == WindowSizing.preferred)
        #expect(WindowSizing.minimum.width <= 1440 && WindowSizing.minimum.height <= 900)
    }
}
