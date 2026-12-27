import AppKit
import SwiftUI

/// Icono de la app: pegatina de la gorra de capitán (`Resources/Icon/app.svg`) sobre un lienzo de 1024 con el
/// margen de la rejilla de iconos de macOS (placa de 824). `Resources/Icon/icono-1024.png` sale de
/// `CrewdeckSnapshots --icon`; `scripts/gen-icon.sh` lo reproduce y monta `AppIcon.icns`.
public struct AppIconView: View {
    public static let canvas: CGFloat = 1024
    /// La placa del SVG ocupa 960 de 1024; a este tamaño queda en los 824 de la rejilla.
    static let art: CGFloat = 824 * 1024 / 960

    let size: CGFloat

    public init(size: CGFloat = AppIconView.canvas) { self.size = size }

    /// Ruta del PNG del icono dentro de la carpeta de recursos.
    public static func url() -> URL {
        Fonts.resourcesDirectory().appendingPathComponent("Icon/icono-1024.png")
    }

    public var body: some View {
        Group {
            if let image = NSImage(contentsOf: Fonts.resourcesDirectory().appendingPathComponent("Icon/app.svg")) {
                Image(nsImage: image).resizable()
            } else {
                Image(systemName: "questionmark.square.dashed").resizable().scaledToFit()
            }
        }
        .frame(width: size * Self.art / Self.canvas, height: size * Self.art / Self.canvas)
        .frame(width: size, height: size)
        .accessibilityLabel("Crewdeck")
    }
}
