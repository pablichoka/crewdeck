import Foundation

// software (contracts/v1.md §5.4). En macOS es solo vista previa.

public struct SoftwareReport: Codable, Sendable, Equatable {
    public let mode: Mode
    public let needsPrivileges: Bool
    public let items: [SoftwareItem]
    public let totalBytes: Int?
}

public struct SoftwareItem: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let source: String
    public let sizeBytes: Int?
    public let lastUsed: Int?
    public let needsPrivileges: Bool?
    public let status: ItemStatus
    public let detail: String?
}
