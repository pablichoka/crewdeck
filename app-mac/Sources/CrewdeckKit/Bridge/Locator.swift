import Foundation

/// Dónde está `crewdeck` (I-02): ruta explícita > `CREWDECK_BIN` (solo DEBUG) > bundle > `~/.local/bin/crewdeck` > error.
public struct Locator: Sendable {
    /// Solo se lee en DEBUG (`CREWDECK_BIN`); en release el entorno no elige el binario.
    public let environment: [String: String]
    /// Ruta dada por el código (p. ej. `CrewdeckSmoke --bin`); tiene prioridad sobre todo lo demás.
    public let explicitBinary: String?
    public let bundleHelper: URL?
    public let home: URL

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        explicitBinary: String? = nil,
        bundleHelper: URL? = Locator.mainBundleHelper,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.environment = environment
        self.explicitBinary = explicitBinary
        self.bundleHelper = bundleHelper
        self.home = home
    }

    /// `<app>/Contents/Helpers/crewdeck`; `nil` si el proceso no corre dentro de un `.app`.
    public static var mainBundleHelper: URL? {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return nil }
        return bundle.appendingPathComponent("Contents/Helpers/crewdeck")
    }

    public var candidates: [String] {
        var list: [String] = []
        if let explicitBinary { list.append(explicitBinary) }
        #if DEBUG
        if let bin = environment["CREWDECK_BIN"], !bin.isEmpty { list.append(bin) }
        #endif
        if let bundleHelper { list.append(bundleHelper.path) }
        list.append(home.appendingPathComponent(".local/bin/crewdeck").path)
        return list
    }

    public func locate() throws -> URL {
        let list = candidates
        for path in list where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        throw BridgeError.binaryNotFound(searched: list)
    }
}
