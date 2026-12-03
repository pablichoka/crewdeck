import SwiftUI

/// Icono de la app (3.2): una «C» de neón verde y la tripulación como cinco puntos con el neón de cada
/// ayudante, sobre el cuadrado redondeado negro. Mismo dibujo que `icono-crewdeck.svg`, pero con el brillo
/// en SwiftUI (CoreSVG ignora los filtros, 1.4.6). Se dibuja en un lienzo de 1024 × 1024.
public struct AppIconView: View {
    public static let canvas: CGFloat = 1024

    /// Centros de los cinco puntos y su color, en unidades del lienzo.
    static let dots: [(x: CGFloat, y: CGFloat, color: Color)] = [
        (530, 402, Theme.green), (630, 452, Theme.cyan), (530, 512, Theme.magenta),
        (630, 572, Theme.amber), (530, 622, Theme.violet),
    ]

    public init() {}

    public var body: some View {
        let glow: CGFloat = 28
        ZStack {
            RoundedRectangle(cornerRadius: 196).fill(Theme.background)
                .frame(width: 864, height: 864)
            RoundedRectangle(cornerRadius: 196).stroke(Theme.border, lineWidth: 8)
                .frame(width: 864, height: 864)
            // «C»: arco de radio 250 centrado en (528,6; 512) con la abertura a la derecha.
            Circle()
                .trim(from: 0.1297, to: 0.8703)
                .stroke(Theme.green, style: StrokeStyle(lineWidth: 64, lineCap: .round))
                .frame(width: 500, height: 500)
                .offset(x: 528.6 - 512)
                .shadow(color: Theme.green.opacity(0.9), radius: glow)
                .shadow(color: Theme.green.opacity(0.5), radius: glow * 2)
            ForEach(Array(Self.dots.enumerated()), id: \.offset) { _, dot in
                Circle().fill(dot.color)
                    .frame(width: 68, height: 68)
                    .shadow(color: dot.color.opacity(0.9), radius: glow * 0.7)
                    .position(x: dot.x, y: dot.y)
            }
        }
        .frame(width: Self.canvas, height: Self.canvas)
    }
}
