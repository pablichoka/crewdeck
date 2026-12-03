import AppKit
import SwiftUI

/// Monigote de un ayudante (3.3): SVG de trazo único en `Resources/Monigotes/<id>.svg`, cargado como
/// plantilla y teñido con el acento. El brillo es `.shadow` de SwiftUI, no un filtro SVG (1.4.6).
public struct Monigote: View {
    let id: String
    let accent: Color
    let size: CGFloat

    public init(id: String, accent: Color, size: CGFloat) {
        self.id = id
        self.accent = accent
        self.size = size
    }

    /// El monigote de un ayudante; `nil` para Inicio y Diagnóstico, que no tienen.
    public init?(route: Route, size: CGFloat) {
        guard Route.helpers.contains(route) else { return nil }
        self.init(id: route.rawValue, accent: route.accent, size: size)
    }

    public var body: some View {
        Group {
            if let image = Self.image(id: id) {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .foregroundStyle(accent)
                    .neonGlow(accent)
            } else {
                // Falta el SVG: se nota en vez de dejar un hueco.
                Image(systemName: "questionmark.square.dashed")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Theme.faint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Ruta del SVG dentro de la carpeta de recursos.
    public static func url(id: String) -> URL {
        Fonts.resourcesDirectory().appendingPathComponent("Monigotes/\(id).svg")
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor static func image(id: String) -> NSImage? {
        if let cached = cache[id] { return cached }
        guard let image = NSImage(contentsOf: url(id: id)) else { return nil }
        image.isTemplate = true
        cache[id] = image
        return image
    }
}
