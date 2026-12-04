import SwiftUI

/// Destinos de la barra lateral (3.5). El primer arranque no es una ruta: es una hoja.
public enum Route: String, CaseIterable, Identifiable, Hashable, Sendable {
    case home, medico, cartografo, barrendero, mayordomo, mecanico, agentes, diagnostico

    public var id: String { rawValue }

    /// Los cinco ayudantes, en el orden de ⌘1 a ⌘5.
    public static let helpers: [Route] = [.medico, .cartografo, .barrendero, .mayordomo, .mecanico]

    public var title: String {
        switch self {
        case .home: return "Inicio"
        case .medico: return "Médico"
        case .cartografo: return "Cartógrafo"
        case .barrendero: return "Barrendero"
        case .mayordomo: return "Mayordomo"
        case .mecanico: return "Mecánico"
        case .agentes: return "Agentes"
        case .diagnostico: return "Diagnóstico"
        }
    }

    /// Comando de `crewdeck` que ejecuta; `nil` en Inicio.
    public var command: String? {
        switch self {
        case .home, .agentes: return nil
        case .medico: return "status"
        case .cartografo: return "analyze"
        case .barrendero: return "clean"
        case .mayordomo: return "software"
        case .mecanico: return "optimize"
        case .diagnostico: return "doctor"
        }
    }

    public var summary: String {
        switch self {
        case .home: return "¿Qué necesitas?"
        case .medico: return "Cómo está tu Mac ahora mismo."
        case .cartografo: return "Qué ocupa tu disco y dónde."
        case .barrendero: return "Limpia cachés y restos que sobran."
        case .mayordomo: return "Tus apps y cuánto ocupa cada una."
        case .mecanico: return "Pequeños ajustes de mantenimiento."
        case .agentes: return "Conecta Claude, Hermes u otro agente por MCP."
        case .diagnostico: return "Si Crewdeck y Mole están en orden."
        }
    }

    public var accent: Color {
        switch self {
        case .home, .medico: return Theme.green
        case .cartografo: return Theme.cyan
        case .barrendero: return Theme.magenta
        case .mayordomo: return Theme.amber
        case .mecanico: return Theme.violet
        case .agentes: return Theme.orange
        case .diagnostico: return Theme.muted
        }
    }

    /// Tecla de ⌘: 0 Inicio, 1 a 5 ayudantes, 6 Agentes, D Diagnóstico.
    public var shortcut: KeyEquivalent {
        switch self {
        case .home: return "0"
        case .medico: return "1"
        case .cartografo: return "2"
        case .barrendero: return "3"
        case .mayordomo: return "4"
        case .mecanico: return "5"
        case .agentes: return "6"
        case .diagnostico: return "d"
        }
    }

    public var shortcutLabel: String {
        "⌘" + String(describing: shortcut.character).uppercased()
    }

    /// Monigote de la ruta (`Resources/Monigotes/<id>.png`): el del ayudante; Inicio no tiene (lleva el logo vectorial).
    public var spriteID: String? {
        self == .home ? nil : rawValue
    }
}
