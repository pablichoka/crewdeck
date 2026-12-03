import Foundation

// clean | optimize (contracts/v1.md §5.3): mismo informe. `Applied` y `Preview` comparten tipo.

public struct ActionReport: Codable, Sendable, Equatable {
    public let mode: Mode
    public let needsPrivileges: Bool
    public let items: [ActionItem]
    public let totalBytes: Int?
}

public struct ActionItem: Codable, Sendable, Equatable {
    public let id: String
    /// En inglés, tal cual de Mole; la app lo traduce por `id` (`Labels`).
    public let label: String
    public let bytes: Int?
    public let count: Int?
    public let needsPrivileges: Bool
    public let status: ItemStatus
    public let detail: String?
}

/// `detail` de un elemento omitido por pedir root.
public let detailNeedsPrivileges = "needs_privileges"
