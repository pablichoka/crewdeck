import Foundation

/// Abre un fichero con la aplicación por defecto. El real es `NSWorkspace.shared.open`; las pruebas usan uno falso.
public protocol Opener: Sendable {
    func open(_ url: URL) throws
}

public enum TerminalError: Error, Equatable, Sendable {
    case cannotWrite(String)
    case cannotOpen(String)
}

/// Desinstalar en macOS (I-08): Crewdeck no borra apps. Escribe un `.command` temporal que ejecuta
/// `crewdeck software` (sin `--json`: la TUI de Mole) y lo abre; el usuario confirma allí.
public struct TerminalLauncher: Sendable {
    public let opener: any Opener
    private let locate: @Sendable () throws -> URL
    private let directory: URL

    public init(
        opener: any Opener,
        locate: @escaping @Sendable () throws -> URL = { try Locator().locate() },
        directory: URL = FileManager.default.temporaryDirectory
    ) {
        self.opener = opener
        self.locate = locate
        self.directory = directory
    }

    /// Entre comillas simples: dentro no se interpreta nada; la comilla simple se cierra, se escapa y se reabre.
    public static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// El script se borra a sí mismo al arrancar (bash ya lo tiene abierto): no queda un `.command` suelto en `/tmp`.
    public static func script(helper: String) -> String {
        "#!/bin/bash\nrm -f -- \"$0\"\nexec \(quote(helper)) software\n"
    }

    /// Escribe el `.command` (permisos 700) y lo pasa al `Opener`. Devuelve su ruta.
    @discardableResult
    public func launch() throws -> URL {
        let helper = try locate().path
        let file = directory.appendingPathComponent("crewdeck-desinstalar-\(UUID().uuidString).command")
        let created = FileManager.default.createFile(
            atPath: file.path, contents: Data(Self.script(helper: helper).utf8), attributes: [.posixPermissions: 0o700])
        guard created else { throw TerminalError.cannotWrite(file.path) }
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            try opener.open(file)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw TerminalError.cannotOpen("\(error)")
        }
        return file
    }
}
