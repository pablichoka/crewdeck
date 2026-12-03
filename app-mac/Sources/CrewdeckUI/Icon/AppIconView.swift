import AppKit
import SwiftUI

/// Icono de la app (3.2) en pixel art: una «C» de neón verde y la tripulación como cinco puntos con el neón
/// de cada ayudante, sobre el cuadrado redondeado negro. Es `Resources/Icon/icono-1024.png` (32 × 32 píxeles
/// ampliados ×32, sin suavizar), generado con `scripts/gen-sprites.py` desde `Monigotes/src/icono.txt`.
/// Se dibuja en un lienzo de 1024 × 1024.
public struct AppIconView: View {
    public static let canvas: CGFloat = 1024

    public init() {}

    /// Ruta del PNG del icono dentro de la carpeta de recursos.
    public static func url() -> URL {
        Fonts.resourcesDirectory().appendingPathComponent("Icon/icono-1024.png")
    }

    public var body: some View {
        Group {
            if let image = NSImage(contentsOf: Self.url()) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.none)
                    .antialiased(false)
            } else {
                Theme.background
            }
        }
        .frame(width: Self.canvas, height: Self.canvas)
    }
}
