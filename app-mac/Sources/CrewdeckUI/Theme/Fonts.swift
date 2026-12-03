import CoreText
import Foundation

/// Registro de las fuentes del bundle (3.4, I-13). Orden: `CREWDECK_RESOURCES`, `Bundle.main`
/// (`Contents/Resources`) y, en desarrollo, `app-mac/Resources`.
public enum Fonts {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var registered = false

    /// Carpeta `Resources` (la que contiene `Fonts/` y `Monigotes/`).
    public static func resourcesDirectory() -> URL {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["CREWDECK_RESOURCES"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        if let main = Bundle.main.resourceURL, fm.fileExists(atPath: main.appendingPathComponent("Fonts").path) {
            return main
        }
        // …/app-mac/Sources/CrewdeckUI/Theme/Fonts.swift → …/app-mac/Resources
        var url = URL(fileURLWithPath: "\(#filePath)")
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("Resources")
    }

    /// Registra los `.ttf` para este proceso. Devuelve cuántos quedaron registrados (0 si faltan).
    @discardableResult
    public static func register() -> Int {
        lock.lock()
        defer { lock.unlock() }
        let dir = resourcesDirectory().appendingPathComponent("Fonts")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let fonts = files.filter { $0.pathExtension == "ttf" }
        if registered { return fonts.count }
        var count = 0
        for url in fonts {
            var error: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) { count += 1 }
        }
        registered = true
        return count
    }
}
