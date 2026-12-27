import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1)
    }
}

/// Paleta «pegatina»: color plano, contorno negro grueso y crema sobre negro OLED (3.1, 3.4). La app va en modo
/// oscuro (I-12); las tarjetas (`sticker`) ponen su contenido en modo claro y cada color se resuelve solo:
/// claro sobre el negro de la pantalla, tinta o un tono más oscuro sobre crema.
public enum Theme {
    // Constantes: no dependen de dónde se pinten.
    public static let ink = Color(hex: 0x161310)
    public static let cream = Color(hex: 0xFFF6E0)
    public static let dangerFill = Color(hex: 0xEE4B36)

    // Superficies y texto (sobre negro / sobre crema)
    public static let background = adaptive(0x000000, 0xF3E9D0)
    public static let surface2 = adaptive(0x1C1914, 0xEFE3C4)
    /// Barra lateral: un punto más clara que el fondo para que se distinga.
    public static let sidebar = Color(hex: 0x1C1914)
    public static let border = adaptive(0x38322A, 0x161310)
    public static let text = adaptive(0xFFF6E0, 0x161310)
    public static let muted = adaptive(0xC9C0AD, 0x4A443A)
    /// Solo texto de 18 pt o más, o no esencial (atajos, decoración).
    public static let faint = adaptive(0x9C9484, 0x6B6455)

    // Acentos: global y uno por ayudante
    public static let green = adaptive(0x22B463, 0x11693A)
    public static let cyan = adaptive(0x12B5D0, 0x0A6576)
    public static let magenta = adaptive(0xF4569B, 0xA82A64)
    public static let amber = adaptive(0xFFBA1F, 0x7A5200)
    public static let violet = adaptive(0x9370EE, 0x5B39B8)
    /// Agentes (MCP).
    public static let orange = adaptive(0xFF7426, 0x9C430C)

    // Estados (no cambian con la sección)
    public static let ok = green
    public static let warning = amber
    public static let danger = adaptive(0xEE4B36, 0xB3261E)
    public static let info = adaptive(0x3F6FE8, 0x2952B8)

    // Familias del gráfico (3.1): rellenos planos con texto en tinta.
    public static let chartFolders = Color(hex: 0x12B5D0)
    public static let chartMedia = Color(hex: 0xF4569B)
    public static let chartDocuments = Color(hex: 0x6F94F0)
    public static let chartCode = Color(hex: 0x9BCB3C)
    public static let chartArchives = Color(hex: 0xFF7426)
    public static let chartApps = Color(hex: 0x9370EE)
    public static let chartDesign = Color(hex: 0xFFBA1F)
    public static let chartSystem = Color(hex: 0xB8AE9A)
    public static let chartUnclassified = Color(hex: 0xD9CFB8)

    private static func adaptive(_ onBlack: UInt32, _ onCream: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? onBlack : onCream
            return NSColor(Color(hex: hex))
        })
    }
}

extension View {
    /// Tarjeta «pegatina»: relleno plano, contorno negro grueso y, dentro, la paleta sobre crema.
    /// El relleno se resuelve fuera de la tarjeta, así un acento usado de relleno conserva su color saturado.
    public func sticker(_ fill: Color = Theme.cream, radius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        return environment(\.colorScheme, .light)
            .background(fill, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.ink, lineWidth: 3))
    }
}

/// Escala tipográfica (3.4): Chakra Petch para la interfaz, JetBrains Mono para cifras y etiquetas.
public enum Typography {
    public static let familyUI = "Chakra Petch"
    public static let familyMono = "JetBrains Mono"

    /// Las vistas piden el tamaño nominal; aquí se agranda lo pequeño para que se lea en un Mac
    /// (11 → 13,5; 13 → 15,5; 14 → 16,5). De 22 en adelante no cambia.
    public static func scaled(_ size: CGFloat) -> CGFloat {
        size < 16 ? max(size + 2.5, 13.5) : size < 22 ? size + 2 : size
    }

    public static func ui(_ size: CGFloat, semibold: Bool = false) -> Font {
        .custom(familyUI, size: scaled(size)).weight(semibold ? .semibold : .medium)
    }

    public static func mono(_ size: CGFloat, semibold: Bool = false) -> Font {
        .custom(familyMono, size: scaled(size)).weight(semibold ? .semibold : .medium)
    }

    /// Nominales: título de inicio 40; título de pantalla 24; texto 14; secundario 13; etiquetas y cifras 11 a 12,5.
    public static let homeTitle = ui(40, semibold: true)
    public static let screenTitle = ui(24, semibold: true)
    public static let body = ui(14)
    public static let secondary = ui(13)
    public static let label = mono(11, semibold: true)
    public static let figure = mono(12.5)
}
