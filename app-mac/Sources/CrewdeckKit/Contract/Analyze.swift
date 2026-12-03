import Foundation

// analyze (contracts/v1.md §5.2).

public struct Analyze: Codable, Sendable, Equatable {
    public let path: String
    public let overview: Bool
    public let scanStatus: ScanStatus
    public let totalBytes: Int
    /// `null` en la vista general.
    public let totalFiles: Int?
    public let entries: [Entry]
    /// `null` en la vista general.
    public let largeFiles: [LargeFile]?
}

public struct Entry: Codable, Sendable, Equatable {
    public let name: String
    public let path: String
    public let sizeBytes: Int
    public let isDir: Bool
    public let scanStatus: ScanStatus
    public let kind: Kind
    public let insight: Bool?
    public let cleanable: Bool?
    public let mounted: Bool?
    public let lastAccess: String?
}

public struct LargeFile: Codable, Sendable, Equatable {
    public let name: String
    public let path: String
    public let sizeBytes: Int
    public let kind: Kind
}
