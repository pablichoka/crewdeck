import AppKit
import SwiftUI

/// Icono de la app: una «C» vectorial de cristal verde neón sobre una base de cristal negro (liquid glass),
/// sin texto, sin puntos de color y sin píxeles. Se dibuja entero en SwiftUI en un lienzo de 1024 × 1024
/// (`Resources/Icon/icono-1024.png` sale de `CrewdeckSnapshots --icon`; `scripts/gen-icon.sh` lo reproduce y
/// monta `AppIcon.icns`). Con `size` menor se escala el mismo dibujo (barra lateral, hoja de primer arranque).
///
/// Capas, de abajo arriba: sombra exterior; squircle continuo de 824 pt (margen de 100 pt, rejilla de iconos de
/// macOS); fondo negro OLED con un resplandor verde muy tenue abajo; reflejo de cristal arriba; la «C» (brillo
/// exterior, cuerpo con degradado, refracción en el fondo del canal, sombra interior para dar grosor, bisel de
/// luz, reflejo especular); borde de luz fino del squircle.
public struct AppIconView: View {
    public static let canvas: CGFloat = 1024
    /// Lado del squircle y esquina continua (rejilla de 1024 con 100 pt de margen).
    static let plate: CGFloat = 824
    static let corner: CGFloat = 186
    /// Verde neón del acento y sus tonos de cristal (claro arriba, profundo abajo).
    static let neon = Color(red: 0.22, green: 1.0, blue: 0.08)
    static let glassHigh = Color(red: 0.80, green: 1.0, blue: 0.72)
    static let glassMid = Color(red: 0.25, green: 1.0, blue: 0.20)
    static let glassLow = Color(red: 0.0, green: 0.55, blue: 0.16)

    let size: CGFloat

    public init(size: CGFloat = AppIconView.canvas) { self.size = size }

    /// Ruta del PNG del icono dentro de la carpeta de recursos.
    public static func url() -> URL {
        Fonts.resourcesDirectory().appendingPathComponent("Icon/icono-1024.png")
    }

    public var body: some View {
        ZStack {
            plateLayer
            CGlass()
        }
        .frame(width: Self.canvas, height: Self.canvas)
        .scaleEffect(size / Self.canvas)
        .frame(width: size, height: size)
        .accessibilityLabel("Crewdeck")
    }

    private var squircle: RoundedRectangle { RoundedRectangle(cornerRadius: Self.corner, style: .continuous) }

    private var plateLayer: some View {
        ZStack {
            // Fondo: negro OLED con profundidad (resplandor verde muy tenue desde abajo y viñeta).
            squircle.fill(Color.black)
            squircle.fill(RadialGradient(colors: [Self.neon.opacity(0.16), .clear],
                                         center: UnitPoint(x: 0.5, y: 1.08), startRadius: 20, endRadius: 560))
            squircle.fill(RadialGradient(colors: [.clear, .black.opacity(0.55)],
                                         center: .center, startRadius: 300, endRadius: 600))
            // Cristal de la base: velo claro arriba que se apaga hacia el centro.
            squircle.fill(LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.03), .clear],
                                         startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.55)))
            // Reflejo curvo superior (casquete elíptico recortado por la base).
            squircle.fill(Color.clear)
                .overlay(alignment: .top) {
                    Ellipse()
                        .fill(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 760, height: 330)
                        .offset(y: -150)
                }
                .clipShape(squircle)
            // Borde de luz: fino, brillante arriba y apagado abajo.
            squircle.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.10), Self.neon.opacity(0.30)],
                               startPoint: .top, endPoint: .bottom), lineWidth: 3)
        }
        .frame(width: Self.plate, height: Self.plate)
        .shadow(color: .black.opacity(0.55), radius: 26, y: 16)
    }
}

/// Forma de la «C»: arco abierto a la derecha con grosor y extremos redondos, como contorno cerrado.
struct CShape: Shape {
    static let radius: CGFloat = 214
    static let width: CGFloat = 168
    /// Medio ángulo de la abertura, en grados.
    static let gap: CGFloat = 38

    func path(in rect: CGRect) -> Path {
        ArcCore().path(in: rect).strokedPath(StrokeStyle(lineWidth: Self.width, lineCap: .round))
    }
}

/// Línea central del arco de la «C» (contorno de `CShape` y núcleo luminoso).
struct ArcCore: Shape {
    func path(in rect: CGRect) -> Path {
        var arc = Path()
        arc.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: CShape.radius,
                   startAngle: .degrees(Double(CShape.gap)), endAngle: .degrees(Double(360 - CShape.gap)), clockwise: false)
        return arc
    }
}

/// La «C» de cristal luminoso con volumen.
struct CGlass: View {
    private var shape: CShape { CShape() }

    var body: some View {
        ZStack {
            // Brillo exterior.
            shape.fill(AppIconView.neon).blur(radius: 40).opacity(0.38)
            shape.fill(AppIconView.neon).blur(radius: 14).opacity(0.5)
            // Cuerpo: claro arriba, verde saturado en el centro, profundo abajo.
            shape.fill(LinearGradient(colors: [AppIconView.glassHigh, AppIconView.glassMid, AppIconView.glassLow],
                                      startPoint: .top, endPoint: .bottom))
            // Refracción: el cristal recoge luz por el borde inferior (luz que atraviesa el grosor).
            shape.fill(LinearGradient(colors: [.clear, AppIconView.glassHigh.opacity(0.55)],
                                      startPoint: UnitPoint(x: 0.5, y: 0.6), endPoint: .bottom))
                .blendMode(.plusLighter)
            // Sombra interior: oscurece los bordes hacia dentro y deja un núcleo brillante (grosor y bisel).
            shape.stroke(Color.black.opacity(0.75), lineWidth: 40)
                .blur(radius: 11)
                .mask(shape)
            // Núcleo luminoso suave del canal.
            ArcCore().stroke(AppIconView.glassHigh.opacity(0.55), style: StrokeStyle(lineWidth: 34, lineCap: .round))
                .blur(radius: 16)
                .mask(shape)
                .blendMode(.plusLighter)
            // Bisel interior: luz rasante en el canto interior superior-izquierdo.
            shape.stroke(LinearGradient(colors: [.white.opacity(0.65), .clear, .clear], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 16)
                .blur(radius: 2.5)
                .mask(shape)
            // Bisel de luz: línea fina clara por el borde superior-izquierdo, tenue por el inferior-derecho.
            shape.stroke(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.15), AppIconView.glassHigh.opacity(0.5)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 5)
            // Reflejo especular: destello alargado sobre el arco superior.
            Capsule()
                .fill(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                .frame(width: 250, height: 30)
                .rotationEffect(.degrees(-24))
                .offset(x: -50, y: -196)
                .blur(radius: 3)
                .mask(shape)
            // Punto de brillo en el extremo superior.
            Circle().fill(.white).frame(width: 26, height: 26).blur(radius: 5).offset(x: 133, y: -167).mask(shape)
        }
    }
}
