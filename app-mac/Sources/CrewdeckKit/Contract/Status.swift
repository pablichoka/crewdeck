import Foundation

// status (contracts/v1.md §5.1). Lo que solo da un SO es opcional.

public struct Status: Codable, Sendable, Equatable {
    public let host: String
    public let platform: String?
    public let collectedAt: String?
    public let uptimeSeconds: Int
    public let procs: Int?
    public let hardware: Hardware
    public let healthScore: Int?
    public let healthScoreMsg: String?
    public let cpu: Cpu
    public let gpu: [Gpu]
    public let memory: Memory
    public let disks: [Disk]
    public let temperatureC: Double?
    public let batteries: [Battery]?
    public let topProcesses: [TopProcess]
    /// Solo Linux.
    public let peripherals: [Peripheral]?
    /// Solo Linux.
    public let topApps: [TopApp]?
    /// Solo Linux.
    public let restartReason: String?
    /// Solo macOS.
    public let bluetooth: [Bluetooth]?
}

public struct Hardware: Codable, Sendable, Equatable {
    public let model: String?
    public let cpuModel: String?
    public let totalRam: String?
    public let diskSize: String?
    public let osVersion: String?
    /// Solo macOS.
    public let refreshRate: String?
}

public struct Cpu: Codable, Sendable, Equatable {
    public let usagePercent: Double
    public let logicalCpus: Int
    public let coreCount: Int?
    public let load1: Double?
    public let load5: Double?
    public let load15: Double?
    /// Solo Linux.
    public let freqAvgMhz: Double?
    public let freqMaxMhz: Double?
}

public struct Gpu: Codable, Sendable, Equatable {
    public let name: String
    public let usagePercent: Double?
    public let coreCount: Int?
    public let note: String?
}

public struct Memory: Codable, Sendable, Equatable {
    public let totalBytes: Int
    public let usedBytes: Int
    public let availableBytes: Int?
    public let swapTotalBytes: Int?
    public let swapUsedBytes: Int?
    public let pressure: String?
}

public struct Disk: Codable, Sendable, Equatable {
    public let mount: String
    public let device: String?
    public let totalBytes: Int
    public let freeBytes: Int
    public let purgeableBytes: Int?
    public let fstype: String?
    public let external: Bool?
}

public struct Battery: Codable, Sendable, Equatable {
    public let percent: Double
    public let status: String?
    public let timeLeft: String?
    public let health: String?
    public let cycleCount: Int?
    public let capacityPercent: Int?
}

public struct TopProcess: Codable, Sendable, Equatable {
    public let pid: Int
    public let name: String
    public let cpuPercent: Double
    public let memoryBytes: Int?
}

public struct Peripheral: Codable, Sendable, Equatable {
    public let name: String
    public let percent: Double?
    public let level: String?
    public let status: String?
}

public struct TopApp: Codable, Sendable, Equatable {
    public let name: String
    public let id: String?
    public let kind: String
    public let pid: Int?
    public let processes: Int
    public let cpuPercent: Double
    public let memoryBytes: Int?
}

public struct Bluetooth: Codable, Sendable, Equatable {
    public let name: String
    public let connected: Bool
    public let battery: String?
}
