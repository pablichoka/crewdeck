import SwiftUI

/// `ImageRenderer` no dibuja `ScrollView` (está respaldado por AppKit). `CrewdeckSnapshots` activa este
/// interruptor para que las pantallas se compongan sin desplazamiento y salgan en las capturas.
public enum SnapshotMode {
    nonisolated(unsafe) public static var isActive = false
    /// Pruebas de tamaño: el contenido se compone a su altura natural (sin recorte), para medirla.
    nonisolated(unsafe) public static var natural = false
}

/// `ScrollView` vertical que en las capturas se pinta como contenido directo.
struct ScreenScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if SnapshotMode.natural {
            content.fixedSize(horizontal: false, vertical: true)
        } else if SnapshotMode.isActive {
            // Contenido anclado arriba y recortado abajo, como la ventana de la app antes de desplazar.
            GeometryReader { proxy in
                content.fixedSize(horizontal: false, vertical: true)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                    .clipped()
            }
        } else {
            ScrollView { content }
        }
    }
}
