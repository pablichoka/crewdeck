import AppKit
import CrewdeckFixtures
import CrewdeckKit
import SwiftUI
import Testing

@testable import CrewdeckUI

/// U3: barra de progreso, figuras de cabecera y de la barra lateral, tamaño de ventana.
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

    // MARK: Figuras de sección

    /// Color sRGB del píxel en el punto (`x`, `y`) de una captura a escala 2.
    private func rgb(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) throws -> [Int] {
        let c = try #require(rep.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB))
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
    }

    private func close(_ a: [Int], _ hex: Int) -> Bool {
        zip(a, [hex >> 16 & 0xFF, hex >> 8 & 0xFF, hex & 0xFF]).allSatisfy { abs($0 - $1) <= 30 }
    }

    @Test func everyHeaderShowsItsOwnStickerAtTheSamePlace() async throws {
        _ = Fonts.register()
        let models = ScreenModels(runner: FixtureRunner(platform: "macos"))
        await models.medico.refresh()
        await models.mayordomo.refresh()
        await models.diagnostico.refresh()
        SnapshotMode.isActive = true
        defer { SnapshotMode.isActive = false }
        // Fondo de la placa de cada SVG.
        let plate: [Route: Int] = [
            .medico: 0x22B463, .cartografo: 0x12B5D0, .barrendero: 0xF4569B, .mayordomo: 0xFFBA1F,
            .mecanico: 0x9370EE, .agentes: 0xFF7426, .diagnostico: 0xEE4B36,
        ]
        for (route, hex) in plate {
            let renderer = ImageRenderer(content: RouteContent(route: route, models: models).frame(width: 979, height: 780))
            renderer.scale = 2
            let tiff = try #require(renderer.nsImage?.tiffRepresentation)
            let rep = try #require(NSBitmapImageRep(data: tiff))
            let found = try rgb(rep, 28 + 4, 28 + Monigote.headerSize / 2)
            #expect(close(found, hex), "\(route.rawValue): la figura no está en la cabecera (\(found))")
        }
    }

    /// El mismo `Theme.text` es crema sobre el negro y tinta dentro de una pegatina.
    @Test func themeColorsFollowTheSurfaceTheyArePaintedOn() throws {
        let view = HStack(spacing: 0) {
            Theme.text.frame(width: 20, height: 20)
            Theme.text.frame(width: 10, height: 10).frame(width: 20, height: 20).sticker(radius: 2)
        }
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let tiff = try #require(renderer.nsImage?.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let onBlack = try rgb(rep, 10, 10)
        let onCream = try rgb(rep, 30, 10)
        #expect(close(onBlack, 0xFFF6E0), "\(onBlack)")
        #expect(close(onCream, 0x161310), "\(onCream)")
    }

    @Test func miniatureFitsTheSidebarRow() {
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
