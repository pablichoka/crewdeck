#if DEBUG
import AppKit
import CrewdeckFixtures
import CrewdeckKit
import CrewdeckUI
import SwiftUI

struct ThrowingTrasher: Trasher {
    func trash(_ url: URL) throws {
        throw NSError(domain: NSCocoaErrorDomain, code: 4, userInfo: [NSLocalizedDescriptionKey: "El archivo “.local” no existe."])
    }
}

/// El runner de muestras con una ruta que falla (para el banner de error del Cartógrafo).
struct GateRunner: CrewdeckRunning {
    static let failingPath = "/fallo"
    /// Con esto activo, toda orden falla: cada pantalla enseña su banner de error.
    nonisolated(unsafe) static var failAll = false
    let inner: FixtureRunner
    init(_ inner: FixtureRunner) { self.inner = inner }

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        if Self.failAll || { if case .analyze(let path) = command { return path == Self.failingPath } else { return false } }() {
            throw BridgeError.cli(
                kind: "io",
                message: "El archivo «.local» no existe. Detalle largo de prueba para el banner: "
                    + String(repeating: "/Users/user/Developer/ruta/larga ", count: 6), exitCode: 1)
        }
        return try await inner.run(command, as: type)
    }
    func cancel(_ command: Command) async {}
}

/// F3: mide, en la ventana REAL de la escena (`Window` de SwiftUI), que barra lateral, cabecera y barra de acciones
/// queden dentro de la ventana con 0/1/2 banners, hoja abierta/cerrada y varios altos. Mide píxeles de la captura
/// compuesta (el árbol de accesibilidad no existe sin tecnologías de asistencia).
///   SCENE_F3=1 CrewdeckScene --out <carpeta>
@MainActor
enum F3Layout {
    static func grab(_ window: NSWindow) -> NSBitmapImageRep? {
        guard
            let image = CGWindowListCreateImage(
                .null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution])
        else { return nil }
        return NSBitmapImageRep(cgImage: image)
    }

    static func save(_ rep: NSBitmapImageRep, _ name: String) {
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: SceneCapture.out.appendingPathComponent(name))
        }
    }

    static func settle(_ ms: Int = 900) async { try? await Task.sleep(for: .milliseconds(ms)) }

    /// Cuenta píxeles (rejilla de 1 pt) de la región (pt desde arriba) que cumplen `match` y devuelve su caja vertical.
    static func scan(
        _ rep: NSBitmapImageRep, window: CGSize, x: ClosedRange<Double>, y: ClosedRange<Double>,
        match: (Double, Double, Double) -> Bool
    ) -> (count: Int, minY: Double, maxY: Double) {
        let scale = Double(rep.pixelsWide) / window.width
        var count = 0
        var minY = Double.infinity
        var maxY = -Double.infinity
        for py in stride(from: max(0, y.lowerBound), through: min(window.height - 0.5, y.upperBound), by: 1) {
            for px in stride(from: max(0, x.lowerBound), through: min(window.width - 0.5, x.upperBound), by: 1) {
                guard let c = rep.colorAt(x: Int(px * scale), y: Int(py * scale))?.usingColorSpace(.sRGB) else { continue }
                if match(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)) {
                    count += 1
                    minY = min(minY, py)
                    maxY = max(maxY, py)
                }
            }
        }
        return (count, minY, maxY)
    }

    /// Mide barra lateral, cabecera y barra de acciones sobre la captura compuesta de la ventana real.
    static func measure(_ rep: NSBitmapImageRep, size: CGSize, sheet: Bool, label: String) -> Bool {
        let level = sheet ? 0.35 : 0.85
        let sidebarText = scan(rep, window: size, x: 20...200, y: 80...(size.height - 10)) { r, g, b in min(r, g, b) > level }
        var rows = Set<Int>()
        for y in stride(from: 80, to: Int(size.height) - 10, by: 4) {
            let hit = scan(rep, window: size, x: 20...200, y: Double(y)...Double(y)) { r, g, b in min(r, g, b) > level }
            if hit.count > 0 { rows.insert(y / 40) }
        }
        let title = scan(rep, window: size, x: 240...(size.width - 20), y: 40...200) { r, g, b in g > 0.6 && b > 0.6 && g - r > 0.35 }
        let danger = scan(rep, window: size, x: 240...(size.width - 20), y: (size.height * 0.6)...size.height) { r, g, b in
            r > 0.75 && r - g > 0.4 && b < 0.6
        }
        var bad: [String] = []
        if sidebarText.count < 150 || rows.count < 5 {
            bad.append("barra lateral vacía (texto \(sidebarText.count) px, \(rows.count) franjas)")
        }
        if !sheet, title.count < 100 { bad.append("cabecera sin título (\(title.count) px)") }
        if !sheet {
            if danger.count < 1500 {
                bad.append("sin botón «Mover a la Papelera…» (\(danger.count) px)")
            } else if danger.maxY > size.height - 12 {
                bad.append("barra de acciones cortada: borde en \(Int(danger.maxY))/\(Int(size.height))")
            }
        }
        print(
            "[\(label)] \(Int(size.width))x\(Int(size.height)) \(bad.isEmpty ? "OK" : "FALLA " + bad.joined(separator: "; "))"
                + " | lateral \(sidebarText.count) px/\(rows.count) franjas, título \(title.count) px, botón rojo \(danger.count) px y=\(danger.count > 0 ? Int(danger.minY) : -1)…\(danger.count > 0 ? Int(danger.maxY) : -1)"
        )
        return bad.isEmpty
    }

    /// Las 8 pantallas con su banner de error (toda orden falla) a alto bajo y alto normal: barra lateral y cabecera dentro.
    static func screens(_ window: NSWindow) async -> Bool {
        GateRunner.failAll = true
        var allOK = true
        for (sizeName, size) in [("800", CGSize(width: 1200, height: 800)), ("minimo", WindowSizing.minimum)] {
            var frame = window.frame
            frame.size = size
            window.setFrame(frame, display: true)
            window.setFrameOrigin(QuietWindow.offscreenOrigin(for: frame.size))
            for route in Route.allCases {
                SceneCapture.models.home.onNavigate?(route)
                await settle(700)
                await SceneCapture.models.refresh(route)
                await settle(1100)
                let label = "pantalla \(route.rawValue) \(sizeName) con error"
                guard let rep = grab(window) else { allOK = false; continue }
                let sz = window.frame.size
                let sidebar = scan(rep, window: sz, x: 20...200, y: 80...(sz.height - 10)) { r, g, b in min(r, g, b) > 0.35 }
                let head = scan(rep, window: sz, x: 240...(sz.width - 20), y: 50...170) { r, g, b in max(r, g, b) - min(r, g, b) > 0.2 || min(r, g, b) > 0.3 }
                let ok = sidebar.count > 150 && head.count > 150
                if !ok { allOK = false }
                print("[\(label)] \(ok ? "OK" : "FALLA") | lateral \(sidebar.count) px, cabecera \(head.count) px")
                save(rep, "f3-pantalla-\(route.rawValue)-\(sizeName).png")
            }
        }
        GateRunner.failAll = false
        return allOK
    }

    static func run(_ window: NSWindow) async {
        let models = SceneCapture.models
        let cart = models.cartografo
        cart.homeDirectory = "/Users/user"
        cart.trash.home = "/Users/user"
        cart.trash.trasher = ThrowingTrasher()
        models.home.onNavigate?(.cartografo)
        await settle(1500)
        await cart.open("/Users/user")
        await settle()
        var allOK = true
        let sizes: [(String, CGSize)] = [
            ("alto", CGSize(width: 1200, height: 1072)), ("800", CGSize(width: 1200, height: 800)), ("minimo", WindowSizing.minimum),
        ]
        for (sizeName, size) in sizes {
            var frame = window.frame
            frame.size = size
            window.setFrame(frame, display: true)
            window.setFrameOrigin(QuietWindow.offscreenOrigin(for: frame.size))
            await settle()
            for banners in 0...2 {
                for sheet in [false, true] {
                    cart.trash.dismiss()
                    cart.trash.clearMoved()
                    await cart.open("/Users/user")
                    if banners == 2 { await cart.open(GateRunner.failingPath) }
                    if let first = cart.current?.data.entries.first { cart.selection = [first.path] }
                    if banners >= 1 {
                        cart.requestTrash()
                        await cart.confirmTrash()
                    }
                    if sheet { cart.requestTrash() }
                    await settle(1100)
                    let label = "\(sizeName) banners=\(banners) hoja=\(sheet)"
                    guard let rep = grab(window) else {
                        print("[\(label)] sin captura")
                        allOK = false
                        continue
                    }
                    if !measure(rep, size: window.frame.size, sheet: sheet, label: label) { allOK = false }
                    save(rep, "f3-\(sizeName)-b\(banners)-\(sheet ? "hoja" : "sin").png")
                }
            }
        }
        if !(await screens(window)) { allOK = false }
        print(allOK ? "F3 TODO DENTRO" : "F3 HAY FALLOS")
        exit(allOK ? 0 : 3)
    }
}
#endif
