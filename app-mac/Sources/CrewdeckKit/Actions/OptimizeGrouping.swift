import Foundation

/// Textos de `detail` de `clean` y `optimize` (resultado previsto o real que da Mole).
public enum ActionDetail {
    public static let needsPrivilegesText = "Pide administrador: se omite"
    public static let asksPasswordText = "Te pedirá la contraseña"

    /// Un `detail` desconocido se muestra tal cual.
    public static func text(_ detail: String?) -> String? {
        guard let detail, !detail.isEmpty else { return nil }
        switch detail {
        case detailNeedsPrivileges: return needsPrivilegesText
        case AdminTask.cancelled: return "Sin permiso: no se hizo"
        case "applied": return "Aplicada"
        case "unchanged": return "Sin cambios"
        case "skipped": return "Omitida"
        case "unavailable": return "No disponible"
        case "attention": return "Requiere atención"
        default: return detail
        }
    }
}

public enum OptimizeGroupKind: CaseIterable, Sendable {
    case willApply, attention, unchanged, skipped, unavailable, needsPrivileges, other

    public var title: String {
        switch self {
        case .willApply: return "Se aplicará"
        case .attention: return "Requiere atención"
        case .unchanged: return "Sin cambios"
        case .skipped: return "Omitida"
        case .unavailable: return "No disponible"
        case .needsPrivileges: return "Con tu contraseña"
        case .other: return "Otras"
        }
    }
}

public struct OptimizeGroup: Equatable, Sendable {
    public let kind: OptimizeGroupKind
    public let items: [ActionItem]
}

/// Vista previa de `optimize` agrupada por `detail` (resultado previsto de Mole, 3.7).
public enum OptimizeGrouping {
    public static func kind(of item: ActionItem) -> OptimizeGroupKind {
        if item.needsPrivileges || item.detail == detailNeedsPrivileges { return .needsPrivileges }
        switch item.detail {
        case "applied": return .willApply
        case nil: return item.status == .pending ? .willApply : .other
        case "attention": return .attention
        case "unchanged": return .unchanged
        case "skipped": return .skipped
        case "unavailable": return .unavailable
        default: return .other
        }
    }

    /// Grupos no vacíos, en el orden de la ficha; dentro de cada uno, el orden de Mole.
    public static func groups(_ items: [ActionItem]) -> [OptimizeGroup] {
        OptimizeGroupKind.allCases.compactMap { kind in
            let members = items.filter { Self.kind(of: $0) == kind }
            return members.isEmpty ? nil : OptimizeGroup(kind: kind, items: members)
        }
    }
}
