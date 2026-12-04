import AppKit
import ObjectiveC

/// Uso responsable de pantalla: toda ventana de pruebas y herramientas de captura nace aquí.
///
/// - La ventana no puede ser key ni main, no activa la app, no está en el Dock ni en Mission Control y no
///   recibe ratón.
/// - Se coloca fuera del área visible de todas las pantallas (a la derecha del máximo `NSScreen.frame`
///   más un margen y muy por debajo), y se ordena con `orderBack`, nunca con `orderFront*`.
/// - Sigue pintándose (backing store `.buffered`, `alphaValue` 1): `cacheDisplay` y la captura compuesta
///   `CGWindowListCreateImage(.optionIncludingWindow)` siguen viendo su contenido.
public final class QuietWindow: NSWindow {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
    public override var isKeyWindow: Bool { keyForTests }

    /// AppKit empuja toda ventana titulada de vuelta al área visible; esta se queda donde se puso.
    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Justo bajo el escritorio: nunca tapa nada.
    public static let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)

    /// Mismas propiedades para una ventana que no se puede subclasificar (la de una escena `Window` de SwiftUI).
    @MainActor public static func quieten(_ window: NSWindow) {
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.level = level
        window.collectionBehavior = [.stationary, .ignoresCycle, .transient, .canJoinAllSpaces]
        window.hidesOnDeactivate = false
        if !(window is QuietWindow) { neverConstrain(type(of: window)) }
        window.orderBack(nil)  // ordenar puede encajar la ventana en pantalla: se aparta después
        window.setFrameOrigin(offscreenOrigin(for: window.frame.size))
        pin(window)
    }

    /// La ventana de una escena de SwiftUI encaja su marco en pantalla (deja ≥ 40 pt visibles); solo en las herramientas
    /// de captura, esa clase deja de hacerlo.
    private static var unconstrained: Set<ObjectIdentifier> = []
    private static func neverConstrain(_ cls: AnyClass) {
        guard unconstrained.insert(ObjectIdentifier(cls)).inserted,
            let method = class_getInstanceMethod(cls, #selector(NSWindow.constrainFrameRect(_:to:)))
        else { return }
        let keep: @convention(block) (AnyObject, NSRect, NSScreen?) -> NSRect = { _, rect, _ in rect }
        method_setImplementation(method, imp_implementationWithBlock(keep))
    }

    /// AppKit o SwiftUI pueden devolver la ventana a la vista (p. ej. al presentar una hoja): si pasa, se vuelve a apartar.
    private static var pinned: [ObjectIdentifier: NSObjectProtocol] = [:]
    @MainActor private static func pin(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        guard pinned[id] == nil else { return }
        pinned[id] = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) else { return }
                window.setFrameOrigin(offscreenOrigin(for: window.frame.size))
            }
        }
    }

    /// Solo para pruebas de teclado: SwiftUI no aplica atajos si la ventana no es key (sin sesión gráfica en primer plano).
    public var keyForTests = false

    /// Origen fuera de toda pantalla: a la derecha del borde mayor y por debajo del menor, con holgura.
    @MainActor public static func offscreenOrigin(for size: CGSize) -> NSPoint {
        let frames = NSScreen.screens.map(\.frame)
        let maxX = frames.map(\.maxX).max() ?? 0
        let minY = frames.map(\.minY).min() ?? 0
        return NSPoint(x: maxX + 4000, y: minY - size.height - 4000)
    }

    /// Ventana silenciosa con `contentRect.size`; `contentRect.origin` se ignora (siempre fuera de pantalla).
    @MainActor public static func make(
        size: CGSize, styleMask: NSWindow.StyleMask = [.borderless], contentView: NSView? = nil
    ) -> QuietWindow {
        // `.prohibited`: sin Dock, sin menú, sin activarse. Si algo ya fijó otra política (app real), no se toca.
        _ = NSApplication.shared
        if NSApp.activationPolicy() == .regular { NSApp.setActivationPolicy(.prohibited) }
        let window = QuietWindow(
            contentRect: NSRect(origin: offscreenOrigin(for: size), size: size), styleMask: styleMask,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if let contentView { window.contentView = contentView }
        quieten(window)
        return window
    }
}
