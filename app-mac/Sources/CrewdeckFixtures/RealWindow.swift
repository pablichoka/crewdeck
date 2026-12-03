import AppKit
import CrewdeckUI
import SwiftUI

/// La ventana real de la app (misma máscara y mismo `AppShell`) para pruebas y capturas fuera de pantalla.
/// `Window` de SwiftUI crea una `NSWindow` titulada, redimensionable y con barra de herramientas unificada.
@MainActor
public final class RealWindow {
    public let window: NSWindow
    public let host: NSHostingView<AnyView>

    public init(models: ScreenModels, route: Route, size: CGSize = CGSize(width: 1200, height: 780)) {
        host = NSHostingView(rootView: AnyView(AppShell(models: models, route: route).frame(minWidth: 960, minHeight: 640)))
        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Crewdeck"
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.setContentSize(size)
        window.orderFrontRegardless()
    }

    /// Deja que SwiftUI monte la ventana y pinta el marco entero (barra de título incluida).
    public func settle(_ ms: Int = 2500) async {
        try? await Task.sleep(for: .milliseconds(ms))
        host.layoutSubtreeIfNeeded()
        window.contentView?.superview?.layoutSubtreeIfNeeded()
    }

    public func bitmap() -> NSBitmapImageRep? {
        guard let frameView = window.contentView?.superview,
            let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds)
        else { return nil }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        return rep
    }

    public func close() { window.orderOut(nil) }

    /// Control cruzado: lo que el servidor de ventanas dibuja de esta ventana (las propias no piden permiso).
    public func compositedPNG() -> Data? {
        guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming])
        else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
