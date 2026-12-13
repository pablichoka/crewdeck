#if DEBUG
import AppKit
import CrewdeckFixtures
import CrewdeckKit
import CrewdeckUI
import SwiftUI

/// C11: la ventana de la app tal y como la crea una escena `Window` de SwiftUI (la de `Crewdeck.app`), no una
/// `NSWindow` montada a mano. Es la única que lleva el armazón nativo completo (barra de título integrada,
/// material de la barra lateral). Se captura con `CGWindowListCreateImage` (el compositor, con material:
/// las ventanas propias no piden permiso de grabación) y se vuelcan sus propiedades.
///   CrewdeckScene --out <carpeta>
@MainActor
enum SceneCapture {
    static let models = ScreenModels(runner: GateRunner(FixtureRunner(platform: "macos", overrides: [.software: "software-real"])))
    static var f3Mode: Bool { ProcessInfo.processInfo.environment["SCENE_F3"] != nil }
    static var queue: [Route] = Route.allCases
    static var collapsed = false

    static var out: URL {
        let args = CommandLine.arguments
        let path = args.firstIndex(of: "--out").map { args[$0 + 1] } ?? "."
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { work() } }
    }


    // MARK: U5: hoja de «Desinstalar…» dentro de la ventana real

    /// Carpeta con `.app` falsos (solo `Info.plist`) para el nombre de cada fila de la muestra: así `Desinstalar…`
    /// sale disponible sin tocar `/Applications`. Todo el flujo corre contra `FixtureRunner`: ni el `crewdeck` real
    /// ni la Papelera real intervienen, y «Deshacer» no se pulsa.
    static func fakeAppsFolder() -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-u5-scene-\(UUID().uuidString)")
        let names = ["App Genérica 3", "App Genérica 42", "App Genérica 2"]
        for (i, name) in names.enumerated() {
            let contents = root.appendingPathComponent("\(name).app/Contents")
            try? FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": "com.acme.generica\(i)", "CFBundleShortVersionString": "3.\(i)"]
            try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }
        return root.path
    }

    /// Captura el contenido de la ventana y de sus hojas, cada una por el compositor (`optionIncludingWindow`):
    /// la ventana está fuera de pantalla, así que no vale capturar «lo que hay en pantalla» bajo su rectángulo.
    static func shot(_ window: NSWindow, _ name: String) {
        func grab(_ w: NSWindow) -> CGImage? {
            CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution])
        }
        guard let base = grab(window),
            let ctx = CGContext(
                data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            print("sin captura de \(name)")
            return
        }
        let scale = Double(base.width) / window.frame.width
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        for sheet in window.sheets {
            guard let image = grab(sheet) else { continue }
            let origin = CGPoint(x: (sheet.frame.minX - window.frame.minX) * scale, y: (sheet.frame.minY - window.frame.minY) * scale)
            ctx.draw(image, in: CGRect(origin: origin, size: CGSize(width: image.width, height: image.height)))
        }
        if let image = ctx.makeImage(),
            let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        {
            try? png.write(to: out.appendingPathComponent(name))
            print("\(name) \(image.width)x\(image.height)")
        }
    }

    static func uninstallSteps(_ window: NSWindow) {
        models.home.onNavigate?(.mayordomo)
        after(2.5) {
            Task { @MainActor in
                guard let item = models.mayordomo.visible.first(where: { if case .available = models.mayordomo.availability(of: $0) { true } else { false } }) else {
                    print("sin fila disponible")
                    exit(1)
                }
                models.mayordomo.selectedKey = models.mayordomo.rows.first { $0.item.id == item.id }?.key
                after(1) { shot(window, "u5-escena-01-fila-seleccionada.png") }
                await models.mayordomo.startUninstall(item)
                after(1.8) {
                    shot(window, "u5-escena-02-hoja-revision.png")
                    models.mayordomo.uninstall.confirmText = "DESINSTALAR"
                    after(1) {
                        shot(window, "u5-escena-03-hoja-lista.png")
                        Task { @MainActor in
                            await models.mayordomo.uninstall.confirm()
                            after(1.5) {
                                shot(window, "u5-escena-04-resultado.png")
                                exit(0)
                            }
                        }
                    }
                }
            }
        }
    }
    static func start() {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        after(4) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title == "Crewdeck" }) ?? NSApp.windows.first else {
                print("sin ventana")
                exit(1)
            }
            QuietWindow.quieten(window)  // sin NSApp.activate ni makeKeyAndOrderFront: fuera de pantalla
            if f3Mode {
                Task { @MainActor in await F3Layout.run(window) }
                return
            }
            print("ventana \(window.frame) máscara \(window.styleMask.rawValue) transparente \(window.titlebarAppearsTransparent)")
            dump(window)
            next(window)
        }
    }

    static func dump(_ window: NSWindow) {
        print("toolbar", window.toolbar?.items.map(\.itemIdentifier.rawValue) ?? [], "fullSizeContentView", window.styleMask.contains(.fullSizeContentView))
        func walk(_ v: NSView, _ d: Int) {
            let name = String(describing: type(of: v))
            if d < 3 || name.contains("Glass") || name.contains("VisualEffect") || name.contains("Backdrop") {
                print("  ", String(repeating: " ", count: d), name, v.frame)
            }
            for s in v.subviews where d < 9 { walk(s, d + 1) }
        }
        if let frame = window.contentView?.superview { walk(frame, 0) }
    }

    static func strip(_ image: CGImage, _ label: String) {
        let rep = NSBitmapImageRep(cgImage: image)
        let s = Double(image.width) / 1200
        var maxSum = 0.0
        var count = 0
        // Franja de la barra de título sobre la columna de contenido (sin semáforos ni botón): y 2…48 pt.
        for y in stride(from: 4.0, through: 48.0, by: 2) {
        for x in stride(from: 232.0, through: 1190.0, by: 5) {
                // `bitmapData` leído con colorAt: sRGB 0…1
                let c = rep.colorAt(x: Int(x * s), y: Int(y * s))?.usingColorSpace(.sRGB)
                let sum = Double((c?.redComponent ?? 1) + (c?.greenComponent ?? 1) + (c?.blueComponent ?? 1))
                if sum > 0.004 { count += 1 }
                maxSum = max(maxSum, sum)
            }
        }
        print("franja \(label): píxeles no negros \(count), suma RGB máx \(maxSum)")
    }

    static func next(_ window: NSWindow) {
        guard !queue.isEmpty else {
            if !collapsed {
                collapsed = true
                NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
                var split: NSSplitView?
                func find(_ v: NSView) { if split == nil, let s = v as? NSSplitView { split = s }; v.subviews.forEach(find) }
                if let root = window.contentView?.superview { find(root) }
                print("splitView \(String(describing: split)) delegate \(String(describing: split?.delegate))")
                if let controller = split?.delegate as? NSSplitViewController {
                    let item = controller.splitViewItems.first
                    print("sidebar item behavior \(String(describing: item?.behavior.rawValue)) (0 default,1 sidebar,2 content list) canCollapse \(String(describing: item?.canCollapse))")
                    controller.toggleSidebar(nil)
                }
                queue = [.mayordomo, .home]
                after(1.5) { next(window) }
                return
            }
            exit(0)
        }
        let route = queue.removeFirst()
        models.home.onNavigate?(route)
        after(1.8) {
            if let image = CGWindowListCreateImage(
                .null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]),
                let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            {
                let name = (collapsed ? "colapsada-" : "") + route.rawValue
                try? png.write(to: out.appendingPathComponent("escena-\(name).png"))
                print("escena-\(name).png \(image.width)x\(image.height)")
                strip(image, name)
            } else {
                print("sin captura compuesta de \(route.rawValue)")
            }
            next(window)
        }
    }
}

@MainActor
final class Quieter: NSObject {
    static let shared = Quieter()
    @objc func update(_ note: Notification) {
        guard let window = note.object as? NSWindow, !window.isSheet, window.level != QuietWindow.level else { return }
        QuietWindow.quieten(window)
    }
}

@main
struct SceneApp: App {
    init() {
        setvbuf(stdout, nil, _IONBF, 0)
        // Sin Dock ni activación; toda ventana que cree SwiftUI se aparta de la vista en cuanto se actualiza.
        NSApplication.shared.setActivationPolicy(.prohibited)
        NotificationCenter.default.addObserver(
            Quieter.shared, selector: #selector(Quieter.update(_:)), name: NSWindow.didUpdateNotification, object: nil)
        Fonts.register()
        Task { @MainActor in
            await SceneCapture.models.home.refresh()
            await SceneCapture.models.mayordomo.refresh()
            await SceneCapture.models.diagnostico.refresh()
        }
        SceneCapture.start()
    }

    var body: some Scene {
        Window("Crewdeck", id: "main") {
            AppShell(models: SceneCapture.models, route: .home)
                .frame(minWidth: WindowSizing.minimum.width, minHeight: WindowSizing.minimum.height)
                .preferredColorScheme(.dark)
        }
        .defaultSize(WindowSizing.defaultSize())
    }
}
#else
import Foundation

@main
struct SceneApp {
    static func main() {
        FileHandle.standardError.write(Data("CrewdeckScene solo existe en un build debug\n".utf8))
        exit(2)
    }
}
#endif
