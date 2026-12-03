import AppKit
import SwiftUI

/// Armazón de la ventana real: barra de título transparente sobre el fondo negro, sin rótulo, y el contenido
/// a pantalla completa. SwiftUI reserva entonces la barra de título como zona segura (`safeAreaInsets.top`),
/// así la barra lateral y la cabecera de cada pantalla nacen por debajo de los semáforos.
public enum WindowChrome {
    @MainActor public static func apply(_ window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .black
        window.isMovableByWindowBackground = true
    }
}

/// Aplica `WindowChrome` a la ventana que contiene la vista.
struct WindowChromeView: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { WindowChrome.apply(window) }
        }
    }

    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
