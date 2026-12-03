import CrewdeckKit
import Foundation

// Humo real, solo lectura: `status` y `analyze <carpeta temporal con 3 ficheros>` con el crewdeck de verdad.
//   CrewdeckSmoke --bin <crewdeck>
// Sale con 0 si los dos decodifican, o con 1 y el motivo.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
guard let i = args.firstIndex(of: "--bin"), i + 1 < args.count else {
    FileHandle.standardError.write(Data("uso: CrewdeckSmoke --bin <crewdeck>\n".utf8))
    exit(2)
}
var environment = ProcessInfo.processInfo.environment
environment["CREWDECK_BIN"] = args[i + 1]
let bridge = CLIBridge(locator: Locator(environment: environment, bundleHelper: nil), environment: environment)

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-smoke-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }
for (name, size) in [("uno.txt", 10), ("dos.csv", 2000), ("tres.pdf", 40000)] {
    try Data(count: size).write(to: folder.appendingPathComponent(name))
}

do {
    let status = try await bridge.run(.status, as: Status.self)
    let s = status.data
    print("status: código \(status.exitCode), host \(s.host), CPU \(s.cpu.usagePercent)%, "
        + "memoria \(Bytes.format(s.memory.usedBytes)) de \(Bytes.format(s.memory.totalBytes)), "
        + "\(s.disks.count) disco(s), salud \(s.healthScore.map(String.init) ?? "n/d")")

    let analyze = try await bridge.run(.analyze(path: folder.path), as: Analyze.self)
    let a = analyze.data
    print("analyze: código \(analyze.exitCode), \(a.path), \(a.entries.count) entradas, "
        + "\(a.totalFiles.map(String.init) ?? "n/d") ficheros, \(Bytes.format(a.totalBytes)), \(a.scanStatus.rawValue)")
    for entry in a.entries {
        print("  \(entry.name) \(Bytes.format(entry.sizeBytes)) \(entry.kind.label ?? "-")")
    }
    guard a.entries.count == 3 else { fail("se esperaban 3 entradas y llegaron \(a.entries.count)") }
    print("OK")
} catch let error as BridgeError {
    fail("fallo: \(error)")
}
