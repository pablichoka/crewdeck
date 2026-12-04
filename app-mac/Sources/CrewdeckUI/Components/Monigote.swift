import AppKit
import SwiftUI

/// Monigote de un ayudante (3.3): sprite en pixel art de 32 × 32 (`Resources/Monigotes/<id>.png`, y
/// `<id>-2.png` como segundo fotograma del reposo). Se pinta con interpolación `.none` y a un tamaño
/// múltiplo de la rejilla en píxeles de pantalla (pasos de 16 pt en retina, de 32 pt en 1x). El brillo es `.shadow` de
/// SwiftUI. La fuente editable está en `Resources/Monigotes/src/*.txt` y `scripts/gen-sprites.py`.
public struct Monigote: View {
    /// Lado de la rejilla del sprite, en píxeles.
    public static let grid: CGFloat = 32
    /// Tamaño del monigote en la cabecera de cada pantalla (48 pt: 1,5 pt por píxel del sprite en retina).
    public static let headerSize: CGFloat = 48
    /// Tamaño del monigote en miniatura de la barra lateral (32 pt: 2 píxeles de pantalla por píxel del sprite en
    /// retina y 1:1 en 1x; cabe en la fila de 44 pt).
    public static let miniatureSize: CGFloat = 32

    let id: String
    let accent: Color
    let size: CGFloat
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    /// `animated`: alterna los dos fotogramas (con el cursor encima); sin efecto con «reducir movimiento».
    public init(id: String, accent: Color, size: CGFloat, animated: Bool = false) {
        self.id = id
        self.accent = accent
        self.size = size
        self.animated = animated
    }

    /// El monigote de un ayudante; `nil` para Inicio y Diagnóstico, que no tienen.
    public init?(route: Route, size: CGFloat, animated: Bool = false) {
        guard Route.helpers.contains(route) else { return nil }
        self.init(id: route.rawValue, accent: route.accent, size: size, animated: animated)
    }

    /// Tamaño dibujado: el mayor múltiplo entero de la rejilla en píxeles de pantalla que cabe en `size`
    /// (con `scale` = `backingScaleFactor`: 1x → pasos de 32 pt, 2x → pasos de 16 pt), así cada píxel del
    /// sprite cubre píxeles de pantalla enteros. Mínimo: un paso (en 1x, 32 pt).
    public static func drawnSize(for size: CGFloat, scale: CGFloat) -> CGFloat {
        let step = grid / max(scale, 1)
        return max(step, (size / step).rounded(.down) * step)
    }

    public var body: some View {
        Group {
            if animated && !reduceMotion {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.5)
                    sprite(frame: tick.isMultiple(of: 2) ? 1 : 2)
                }
            } else {
                sprite(frame: 1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func sprite(frame: Int) -> some View {
        let drawn = Self.drawnSize(for: size, scale: displayScale)
        if let image = Self.image(id: id, frame: frame) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.none)
                .antialiased(false)
                .frame(width: drawn, height: drawn)
                .neonGlow(accent)
        } else {
            // Falta el sprite: se nota en vez de dejar un hueco.
            Image(systemName: "questionmark.square.dashed")
                .resizable()
                .scaledToFit()
                .frame(width: drawn, height: drawn)
                .foregroundStyle(Theme.faint)
        }
    }

    /// Ruta del PNG (`frame` 1 o 2; `scale` vacío, `@4x` o `@8x`) dentro de la carpeta de recursos.
    public static func url(id: String, frame: Int = 1, scale: String = "") -> URL {
        let stem = frame == 1 ? id : "\(id)-\(frame)"
        return Fonts.resourcesDirectory().appendingPathComponent("Monigotes/\(stem)\(scale).png")
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor static func image(id: String, frame: Int = 1) -> NSImage? {
        let key = "\(id)#\(frame)"
        if let cached = cache[key] { return cached }
        guard let image = NSImage(contentsOf: url(id: id, frame: frame)) else { return nil }
        cache[key] = image
        return image
    }
}
