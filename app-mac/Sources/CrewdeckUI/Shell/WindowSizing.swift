import AppKit
import SwiftUI

/// Tamaño de la ventana principal (U3). El tamaño por defecto es el que deja ver sin desplazar la pantalla más
/// alta que no es una lista (Médico: 1013 pt de contenido medido con datos de muestra más 52 pt de barra de
/// título), acotado al área visible de la pantalla. El mínimo sigue siendo 960 × 640 para que la ventana quepa
/// también en pantallas pequeñas (allí las pantallas altas desplazan). SwiftUI guarda el tamaño que fije el
/// usuario (`NSWindow Frame main`) y ese valor manda sobre el de aquí.
public enum WindowSizing {
    public static let minimum = CGSize(width: 960, height: 640)
    /// Alto de la barra de título integrada de la ventana real (`NSTitlebarContainerView`: 52 pt, medido con CrewdeckScene).
    public static let titlebarHeight: CGFloat = 52
    /// Tamaño deseado: 1200 de ancho (barra lateral de 220 + 980 de contenido) y alto para Médico con holgura.
    public static let preferred = CGSize(width: 1200, height: 1072)
    /// Área visible que se supone si no hay pantalla (portátil habitual).
    public static let fallbackVisible = CGSize(width: 1440, height: 900)

    /// El mayor tamaño deseado que cabe en `visible`, sin bajar del mínimo.
    public static func defaultSize(visible: CGSize) -> CGSize {
        CGSize(
            width: max(minimum.width, min(preferred.width, visible.width)),
            height: max(minimum.height, min(preferred.height, visible.height)))
    }

    /// Tamaño por defecto para la pantalla principal de este Mac (`visibleFrame`: sin barra de menús ni Dock).
    @MainActor public static func defaultSize() -> CGSize {
        defaultSize(visible: NSScreen.main?.visibleFrame.size ?? fallbackVisible)
    }
}
