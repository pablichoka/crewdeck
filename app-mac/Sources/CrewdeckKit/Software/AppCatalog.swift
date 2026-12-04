import Foundation

/// Un `.app` encontrado en disco: lo justo para decidir si se puede desinstalar y para enseñarlo en la hoja.
public struct AppRef: Sendable, Equatable {
    public let path: String
    public let bundleId: String?
    public let version: String?
    public let displayName: String

    public init(path: String, bundleId: String?, version: String?, displayName: String) {
        self.path = path
        self.bundleId = bundleId
        self.version = version
        self.displayName = displayName
    }

    /// Por qué Crewdeck no la desinstala (`nil` si se puede). Replica la regla del núcleo (`app_protected`).
    public var protectionReason: String? {
        if let bundleId, bundleId.lowercased().hasPrefix("com.apple.") {
            return "Es una app de Apple: macOS la protege y Crewdeck no la toca."
        }
        return nil
    }
}

/// Localiza el `.app` de una fila del Mayordomo. `crewdeck software` da el nombre que Mole muestra
/// (`Pages`, `Code`, `Cua Driver`), no la ruta, y no siempre coincide con el nombre del fichero
/// (`Pages Creator Studio.app`, `Visual Studio Code.app`): se busca por nombre de fichero y, si no, por
/// `CFBundleName` y `CFBundleDisplayName`. Solo lee (carpetas y `Info.plist`).
public struct AppCatalog: Sendable {
    public static var defaultRoots: [String] { ["/Applications", NSHomeDirectory() + "/Applications"] }

    private struct Entry: Sendable {
        let ref: AppRef
        let keys: [String]
    }

    private let entries: [Entry]

    /// Recorre las carpetas de apps y una subcarpeta (`Utilities`), como el núcleo.
    public init(roots: [String] = AppCatalog.defaultRoots) {
        var found: [Entry] = []
        let fm = FileManager.default
        for root in roots {
            for path in Self.apps(in: root, fileManager: fm) {
                found.append(Self.entry(at: path))
            }
        }
        entries = found
    }

    /// El `.app` de una fila por su nombre; `nil` si no está en esas carpetas.
    public func resolve(name: String) -> AppRef? {
        let wanted = Self.key(name)
        guard !wanted.isEmpty else { return nil }
        // Primero el nombre de fichero (lo más fiable) y luego los nombres del `Info.plist`.
        if let hit = entries.first(where: { $0.keys.first == wanted }) { return hit.ref }
        return entries.first(where: { $0.keys.dropFirst().contains(wanted) })?.ref
    }

    public var count: Int { entries.count }

    // MARK: Piezas

    private static func apps(in root: String, fileManager fm: FileManager) -> [String] {
        guard let names = try? fm.contentsOfDirectory(atPath: root).sorted() else { return [] }
        var result: [String] = []
        for name in names {
            let path = root + "/" + name
            if name.hasSuffix(".app") {
                result.append(path)
            } else if !name.hasPrefix("."), let inner = try? fm.contentsOfDirectory(atPath: path) {
                for child in inner.sorted() where child.hasSuffix(".app") { result.append(path + "/" + child) }
            }
        }
        return result
    }

    private static func entry(at path: String) -> Entry {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let plist = readPlist(path + "/Contents/Info.plist")
        let display = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String) ?? stem
        let ref = AppRef(
            path: path, bundleId: plist["CFBundleIdentifier"] as? String,
            version: (plist["CFBundleShortVersionString"] as? String) ?? (plist["CFBundleVersion"] as? String),
            displayName: display)
        let keys = [stem, plist["CFBundleName"] as? String, plist["CFBundleDisplayName"] as? String]
            .compactMap { $0 }.map(key)
        return Entry(ref: ref, keys: keys)
    }

    private static func readPlist(_ path: String) -> [String: Any] {
        guard let data = FileManager.default.contents(atPath: path),
            let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
            let dictionary = object as? [String: Any]
        else { return [:] }
        return dictionary
    }

    /// Solo letras y cifras, sin acentos ni mayúsculas: `Cua Driver` = `CuaDriver`, y el carácter invisible
    /// que Mole deja delante de `WhatsApp` no cuenta.
    static func key(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_ES"))
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}
