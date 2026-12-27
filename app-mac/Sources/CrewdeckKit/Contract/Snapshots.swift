import Foundation

// crewdeck snapshots (contracts/v1.md §5.7).

public struct SnapshotItem: Codable, Sendable, Equatable {
    public let date: String
    public let status: ItemStatus
    public let detail: String?
}

public struct SnapshotsReport: Codable, Sendable, Equatable {
    public let mode: Mode
    public let items: [SnapshotItem]
    public let freeBytes: Int?
    public let freedBytes: Int
}
