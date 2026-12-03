import Foundation

// doctor (contracts/v1.md §7, 12.9). Sale con 0, 8 o 9; los tres traen informe.

public struct Check: Codable, Sendable, Equatable {
    public let id: String
    public let status: CheckStatus
    public let detail: String?
    public let hint: String?
}

public struct DoctorSummary: Codable, Sendable, Equatable {
    public let ok: Int
    public let warn: Int
    public let error: Int
    public let skipped: Int
}

public struct DoctorReport: Codable, Sendable, Equatable {
    public let summary: DoctorSummary
    public let checks: [Check]
}
