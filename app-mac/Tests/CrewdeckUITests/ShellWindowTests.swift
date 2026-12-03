import AppKit
import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

/// C11: propiedades del armazón nativo (NavigationSplitView) en la ventana real. `cacheDisplay` no pinta el
/// material (vibrancy) y las capturas compuestas del compositor solo las admite la herramienta `CrewdeckScene`
/// (ventana de una escena `Window`), así que aquí se comprueban las propiedades que lo producen.
@Suite(.serialized) @MainActor struct ShellWindowTests {
    func open(_ route: Route = .mayordomo) async -> RealWindow {
        _ = NSApplication.shared
        Fonts.register()
        let models = ScreenModels(runner: FixtureRunner(platform: "macos", overrides: [.software: "software-real"]))
        await models.mayordomo.refresh()
        let real = RealWindow(models: models, route: route)
        await real.settle()
        return real
    }

    static func descendants(of view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap { descendants(of: $0) } }

    static func splitController(_ window: NSWindow) -> NSSplitViewController? {
        let split = descendants(of: window.contentView!.superview!).compactMap { $0 as? NSSplitView }.first
        return split?.delegate as? NSSplitViewController
    }

    @Test func sidebarIsANativeSidebarWithMaterialAndToggleButton() async throws {
        let real = await open()
        defer { real.close() }
        let controller = try #require(Self.splitController(real.window), "no hay NSSplitViewController (NavigationSplitView)")
        let item = try #require(controller.splitViewItems.first)
        #expect(item.behavior == .sidebar)
        #expect(item.canCollapse)
        // Material de la barra lateral: vista de efecto/cristal nativa dentro de la columna lateral.
        let kinds = Self.descendants(of: item.viewController.view.superview ?? item.viewController.view).map { String(describing: type(of: $0)) }
        let all = Self.descendants(of: real.window.contentView!.superview!).map { String(describing: type(of: $0)) }
        #expect(all.contains { $0.contains("GlassEffect") || $0.contains("VisualEffect") || $0.contains("Backdrop") }, "sin material en la barra lateral: \(kinds)")
        // Botón de mostrar/ocultar de la barra de herramientas.
        let ids = real.window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? []
        #expect(ids.contains { $0.contains("toggleSidebar") }, "sin botón de barra lateral: \(ids)")
    }

    @Test func toggleSidebarCollapsesAndExpands() async throws {
        let real = await open()
        defer { real.close() }
        let controller = try #require(Self.splitController(real.window))
        let item = try #require(controller.splitViewItems.first)
        #expect(!item.isCollapsed)
        controller.toggleSidebar(nil)
        await real.settle(1200)
        #expect(item.isCollapsed)
        controller.toggleSidebar(nil)
        await real.settle(1200)
        #expect(!item.isCollapsed)
    }

    /// Barra lateral y cabecera por debajo de los semáforos: la zona segura de cada columna cubre la barra de título.
    /// (Offscreen la barra lateral no pinta su material, así que se mide la zona segura, no los píxeles.)
    @Test func columnsReserveTheTitleBarAsSafeArea() async throws {
        let real = await open()
        defer { real.close() }
        let w = real.window
        let button = try #require(w.standardWindowButton(.closeButton))
        let lightsBottomFromTop = w.frame.height - button.convert(button.bounds, to: nil).minY
        let hosts = Self.descendants(of: w.contentView!.superview!).filter { String(describing: type(of: $0)).contains("HostingView") }
        func topEdge(_ v: NSView) -> Double { w.frame.height - v.convert(v.bounds, to: nil).maxY }
        let sidebar = try #require(hosts.first { abs($0.frame.width - Sidebar.width) < 1 }, "sin vista de la barra lateral")
        let detail = try #require(hosts.first { $0.frame.width > 600 && String(describing: type(of: $0)).contains("ColumnView") }, "sin vista del detalle")
        #expect(topEdge(sidebar) + Double(sidebar.safeAreaInsets.top) >= lightsBottomFromTop, "la barra lateral empieza bajo los semáforos")
        #expect(topEdge(detail) + Double(detail.safeAreaInsets.top) >= lightsBottomFromTop, "el detalle empieza bajo la barra de título")
    }

    @Test func titlebarIsTransparentBlackWithoutTitleOrSeparator() async throws {
        let real = await open()
        defer { real.close() }
        let w = real.window
        #expect(w.styleMask.contains(.fullSizeContentView))
        #expect(w.titlebarAppearsTransparent)
        #expect(w.titlebarSeparatorStyle == .none)
        let bg = w.backgroundColor?.usingColorSpace(.sRGB)
        #expect((bg?.redComponent ?? 1) + (bg?.greenComponent ?? 1) + (bg?.blueComponent ?? 1) == 0, "el fondo de la ventana no es negro puro")
    }

    @Test func windowContentNeverOverflowsAndTitleStripIsPureBlackForEveryRoute() async throws {
        for route in Route.allCases where route != .home {  // Inicio abre la hoja de primer arranque (atenúa la ventana)
            let real = await open(route)
            defer { real.close() }
            // La columna de contenido no exige más alto que la ventana (el texto de Mayordomo lo hacía: 1169 pt).
            let split = try #require(Self.descendants(of: real.window.contentView!.superview!).compactMap { $0 as? NSSplitView }.first)
            #expect(split.frame.height <= real.host.frame.height + 0.5, "\(route): la ventana se desborda (\(split.frame.height) > \(real.host.frame.height))")
            // Franja de la barra de título sobre la columna de contenido: negro puro, sin rótulo.
            let rep = try #require(real.bitmap())
            let scale = Double(rep.pixelsWide) / real.window.frame.width
            var lit = 0
            for y in stride(from: 4.0, through: 40.0, by: 2) {
                for x in stride(from: 240.0, through: 1190.0, by: 5) {
                    let c = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB)
                    if (c?.redComponent ?? 1) + (c?.greenComponent ?? 1) + (c?.blueComponent ?? 1) > 0.004 { lit += 1 }
                }
            }
            #expect(lit == 0, "\(route): franja de la barra de título no negra (\(lit) píxeles)")
        }
    }

    @Test func shortcutsAreUnique() {
        let labels = Route.allCases.map(\.shortcutLabel)
        #expect(Set(labels).count == labels.count, "atajos repetidos: \(labels)")
    }
}
