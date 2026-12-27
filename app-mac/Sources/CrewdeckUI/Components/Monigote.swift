import AppKit
import SwiftUI

/// Figura de un ayudante: pegatina vectorial (`Resources/Monigotes/<id>.svg`).
public struct Monigote: View {
    /// Tamaño en la cabecera de cada pantalla.
    public static let headerSize: CGFloat = 48
    /// Tamaño en la barra lateral (cabe en la fila de 44 pt).
    public static let miniatureSize: CGFloat = 32

    let id: String
    let size: CGFloat

    public init(id: String, size: CGFloat) {
        self.id = id
        self.size = size
    }

    /// La figura de un ayudante; `nil` para Inicio y Diagnóstico.
    public init?(route: Route, size: CGFloat) {
        guard Route.helpers.contains(route) else { return nil }
        self.init(id: route.rawValue, size: size)
    }

    public var body: some View {
        Group {
            if let image = Self.image(id: id) {
                Image(nsImage: image).resizable()
            } else {
                // Falta el dibujo: se nota en vez de dejar un hueco.
                Image(systemName: "questionmark.square.dashed").resizable().scaledToFit().foregroundStyle(Theme.faint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    public static func url(id: String) -> URL {
        Fonts.resourcesDirectory().appendingPathComponent("Monigotes/\(id).svg")
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor static func image(id: String) -> NSImage? {
        if let cached = cache[id] { return cached }
        guard let image = NSImage(contentsOf: url(id: id)) else { return nil }
        cache[id] = image
        return image
    }
}
