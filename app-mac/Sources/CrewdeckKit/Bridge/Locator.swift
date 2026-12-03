import Foundation

/// Dónde está `crewdeck` (I-02): `CREWDECK_BIN` (solo desarrollo) > bundle > `~/.local/bin/crewdeck` > error.
public struct Locator: Sendable {
    public let environment: [String: String]
    public let bundleHelper: URL?
    public let home: URL

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundleHelper: URL? = Locator.mainBundleHelper,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.environment = environment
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
        if let bin = environment["CREWDECK_BIN"], !bin.isEmpty { list.append(bin) }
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
