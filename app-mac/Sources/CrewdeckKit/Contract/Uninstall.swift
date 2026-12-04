import Foundation

// software leftovers y software uninstall (contracts/v1.md §5.5 y §5.6).

/// La app que se desinstala.
public struct UninstallApp: Codable, Sendable, Equatable {
    public let bundleId: String
    public let name: String
    public let path: String
    public let sizeBytes: Int?
    public let running: Bool
}

/// Confianza con que un resto es de la app. Los valores del contrato son literales en español.
public enum LeftoverConfidence: String, Codable, Sendable, Equatable, CaseIterable {
    case exacta, probable, compartido

    public var title: String {
        switch self {
        case .exacta: return "Exactos"
        case .probable: return "Probables"
        case .compartido: return "Compartidos"
        }
    }

    public var explanation: String {
        switch self {
        case .exacta: return "Llevan el identificador de la app."
        case .probable: return "Llevan el nombre de la app."
        case .compartido:
            return "Carpeta del fabricante: puede que otras apps suyas la usen. No se marcan solas; bórrala solo si no usas nada más de ese fabricante."
        }
    }
}

public struct Leftover: Codable, Sendable, Equatable {
    public let path: String
    public let sizeBytes: Int?
    public let category: String
    public let confidence: LeftoverConfidence
    public let preselected: Bool
}

/// Algo que existe pero no se ofrece (p. ej. una carpeta que macOS no deja leer sin Acceso total al disco).
public struct LeftoverExcluded: Codable, Sendable, Equatable {
    public let path: String
    public let reason: String
}

public struct HomebrewCask: Codable, Sendable, Equatable {
    public let token: String
    public let path: String
    public let uninstallCommand: String
}

public struct PkgReceipt: Codable, Sendable, Equatable {
    public let id: String
    public let path: String
}

public struct SoftwareLeftovers: Codable, Sendable, Equatable {
    public let app: UninstallApp
    public let leftovers: [Leftover]
    public let excluded: [LeftoverExcluded]
    public let homebrewCask: HomebrewCask?
    public let receipts: [PkgReceipt]
    public let preselectedBytes: Int?
}

public enum UninstallRole: String, Codable, Sendable, Equatable { case app, leftover }

public struct UninstallItem: Codable, Sendable, Equatable {
    public let path: String
    public let role: UninstallRole
    public let confidence: LeftoverConfidence?
    public let category: String?
    public let sizeBytes: Int?
    public let status: ItemStatus
    public let trashPath: String?
    public let detail: String?
}

public struct SoftwareUninstall: Codable, Sendable, Equatable {
    public let mode: Mode
    public let app: UninstallApp
    public let items: [UninstallItem]
    public let freedBytes: Int?
    public let homebrewCask: HomebrewCask?
    /// `true` si se paró a mitad (SIGTERM/SIGINT): `items` es el informe parcial. Ausente en núcleos viejos.
    public let cancelled: Bool?
}
