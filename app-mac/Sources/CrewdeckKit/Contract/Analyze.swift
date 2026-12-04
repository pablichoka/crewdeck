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
    /// Carpetas que no se pudieron abrir (vacía en un análisis completo). Aditivo: un core anterior no lo manda.
    public let unread: [Unread]

    public init(
        path: String, overview: Bool, scanStatus: ScanStatus, totalBytes: Int, totalFiles: Int?,
        entries: [Entry], largeFiles: [LargeFile]?, unread: [Unread] = []
    ) {
        self.path = path
        self.overview = overview
        self.scanStatus = scanStatus
        self.totalBytes = totalBytes
        self.totalFiles = totalFiles
        self.entries = entries
        self.largeFiles = largeFiles
        self.unread = unread
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        overview = try c.decode(Bool.self, forKey: .overview)
        scanStatus = try c.decode(ScanStatus.self, forKey: .scanStatus)
        totalBytes = try c.decode(Int.self, forKey: .totalBytes)
        totalFiles = try c.decodeIfPresent(Int.self, forKey: .totalFiles)
        entries = try c.decode([Entry].self, forKey: .entries)
        largeFiles = try c.decodeIfPresent([LargeFile].self, forKey: .largeFiles)
        unread = try c.decodeIfPresent([Unread].self, forKey: .unread) ?? []
    }
}

/// Por qué una carpeta no se pudo leer (`unread[].reason`).
public enum UnreadReason: String, Codable, Sendable, Equatable {
    /// macOS la protege: hace falta Acceso Completo al Disco.
    case permission
    /// No existe (enlace roto, carpeta borrada durante el análisis).
    case missing
    /// Permisos POSIX de otro usuario.
    case otherUser = "other_user"
    case error
}

public struct Unread: Codable, Sendable, Equatable {
    public let path: String
    public let reason: UnreadReason
    public let detail: String?

    public init(path: String, reason: UnreadReason, detail: String? = nil) {
        self.path = path
        self.reason = reason
        self.detail = detail
    }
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

    public init(
        name: String, path: String, sizeBytes: Int, isDir: Bool, scanStatus: ScanStatus, kind: Kind,
        insight: Bool? = nil, cleanable: Bool? = nil, mounted: Bool? = nil, lastAccess: String? = nil
    ) {
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.isDir = isDir
        self.scanStatus = scanStatus
        self.kind = kind
        self.insight = insight
        self.cleanable = cleanable
        self.mounted = mounted
        self.lastAccess = lastAccess
    }
}

public struct LargeFile: Codable, Sendable, Equatable {
    public let name: String
    public let path: String
    public let sizeBytes: Int
    public let kind: Kind

    public init(name: String, path: String, sizeBytes: Int, kind: Kind) {
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.kind = kind
    }
}
