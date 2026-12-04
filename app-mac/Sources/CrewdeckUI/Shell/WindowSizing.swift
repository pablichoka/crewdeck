import AppKit
import SwiftUI

/// Tamaño de la ventana principal (U3).
///
/// **Qué garantiza:** el tamaño por defecto es `mín(tamaño deseado, área visible)` por eje, sin bajar nunca del mínimo
/// 960 × 640. Es decir, la ventana CABE en la pantalla; no garantiza que no haya desplazamiento.
///
/// **Qué NO garantiza (decisión registrada en `docs/plan.md`):** el tamaño deseado (1200 × 1072) es lo que deja ver
/// Médico, la pantalla más alta que no es una lista, sin desplazar: 1013 pt de contenido medido con datos de muestra
/// más 52 pt de barra de título = 1065 pt. Solo hay pantallas sin desplazamiento si el área visible mide ≥ ~1065 pt;
/// en un portátil de 1440 × 900 (≈ 875 pt visibles) Médico desplaza ~190 pt y se acepta. Agentes y Diagnóstico
/// desplazan por diseño (páginas largas). SwiftUI guarda el tamaño que fije el usuario (`NSWindow Frame main`) y ese
/// valor manda sobre el de aquí.
public enum WindowSizing {
    public static let minimum = CGSize(width: 960, height: 640)
    /// Alto de la barra de título integrada de la ventana real (`NSTitlebarContainerView`: 52 pt, medido con CrewdeckScene).
    public static let titlebarHeight: CGFloat = 52
    /// Tamaño deseado: 1200 de ancho (barra lateral de 220 + 980 de contenido) y alto para Médico sin desplazar (1065 pt + holgura).
    public static let preferred = CGSize(width: 1200, height: 1072)
    /// Área visible que se supone si no hay pantalla (portátil habitual).
    public static let fallbackVisible = CGSize(width: 1440, height: 900)

    /// `mín(deseado, visible)` por eje, sin bajar del mínimo: la ventana cabe, aunque el contenido pueda desplazar.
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
