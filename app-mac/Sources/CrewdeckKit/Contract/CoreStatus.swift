import Foundation

// core status | update | rollback (contracts/v1.md §7).

public struct Platform: Codable, Sendable, Equatable {
    public let os: String
    public let arch: String
}

public struct Installed: Codable, Sendable, Equatable {
    public let version: String
    public let moleVersion: String
    public let moleRef: String
    public let moleCommit: String
    public let patches: [String]
    public let path: String
    /// `verified` o `unsigned`.
    public let signature: String
    public let installedAt: String
}

public struct CoreSource: Codable, Sendable, Equatable {
    /// `folder`, `https` o `github`.
    public let kind: String
    public let location: String
    /// `flag`, `config` o `default`.
    public let from: String
}

public struct Available: Codable, Sendable, Equatable {
    public let checked: Bool
    public let version: String?
    public let newer: Bool?
    public let compatible: Bool?
    public let error: String?
}

public struct CoreStatus: Codable, Sendable, Equatable {
    public let platform: Platform
    public let installed: Installed?
    public let previous: Installed?
    public let source: CoreSource?
    public let available: Available
}

public enum UpdateResult: String, Codable, Sendable, Equatable {
    case updated
    case alreadyCurrent = "already_current"
    case reinstalled
}

public struct Smoke: Codable, Sendable, Equatable {
    public let version: Bool
    public let statusJson: Bool
    public let analyzeJson: Bool
    public let sudoBlocked: Bool
    public let updateGuard: Bool
}

public struct CoreUpdate: Codable, Sendable, Equatable {
    public let result: UpdateResult
    public let from: Installed?
    public let to: Installed
    public let signature: String
    public let smoke: Smoke
}

public struct CoreRollback: Codable, Sendable, Equatable {
    public let from: Installed
    public let to: Installed
}
