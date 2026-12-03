import AppKit
import SwiftUI

/// Barra de título de la ventana real: fondo negro puro continuo sobre la columna de contenido, sin rótulo,
/// sin separador y sin material (la barra lateral conserva su cristal, que es de su columna).
public enum WindowChrome {
    @MainActor public static func apply(_ window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .black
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

/// Fondo de la ventana negro puro (macOS 15+: `containerBackground`; antes lo pone `WindowChrome`).
struct BlackWindowBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.containerBackground(Theme.background, for: .window)
        } else {
            content
        }
    }
}
