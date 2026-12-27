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

/// Paleta y escala tipográfica de la propuesta (3.1, 3.4). Solo modo oscuro (I-12).
public enum Theme {
    // Superficies y texto
    public static let background = Color(hex: 0x000000)
    public static let surface = Color(hex: 0x0B0B0F)
    public static let surface2 = Color(hex: 0x14141A)
    public static let border = Color(hex: 0x26262E)
    public static let text = Color(hex: 0xFFFFFF)
    public static let muted = Color(hex: 0xBABAC4)
    /// Solo texto de 18 pt o más, o no esencial (atajos, decoración).
    public static let faint = Color(hex: 0x91919C)

    // Acentos: global y uno por ayudante
    public static let green = Color(hex: 0x39FF14)
    public static let cyan = Color(hex: 0x00E5FF)
    public static let magenta = Color(hex: 0xFF2BD6)
    public static let amber = Color(hex: 0xFFB000)
    public static let violet = Color(hex: 0xB266FF)
    /// Agentes (MCP).
    public static let orange = Color(hex: 0xFF6A00)

    // Estados (no cambian con la sección)
    public static let ok = Color(hex: 0x00FF9C)
    public static let warning = Color(hex: 0xFFE600)
    public static let danger = Color(hex: 0xFF3B5C)
    public static let info = Color(hex: 0x4D9DFF)

    // Familias del gráfico (3.1)
    public static let chartMedia = Color(hex: 0xFF6EC7)
    public static let chartDocuments = Color(hex: 0x4D9DFF)
    public static let chartCode = Color(hex: 0xC6FF00)
    public static let chartArchives = Color(hex: 0xFF7A1A)
    public static let chartApps = Color(hex: 0xB266FF)
    public static let chartDesign = Color(hex: 0xFFE600)
    public static let chartSystem = Color(hex: 0x9A9AA5)
    public static let chartUnclassified = Color(hex: 0x6B6B76)

    /// Brillo neón de monigotes y bordes activos; nunca en texto corrido.
    public static let glowOpacity = 0.6
    public static let glowRadius: CGFloat = 6
}

extension View {
    /// Brillo neón con el color de acento (3.1).
    public func neonGlow(_ color: Color) -> some View {
        shadow(color: color.opacity(Theme.glowOpacity), radius: Theme.glowRadius)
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
