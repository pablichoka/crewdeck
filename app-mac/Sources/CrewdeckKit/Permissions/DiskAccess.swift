import Darwin
import Foundation

/// Estado del Acceso Completo al Disco (3.11).
public enum DiskAccess: Sendable, Equatable {
    case granted
    case denied
    /// La sonda no pudo decidirlo (no hay carpeta protegida que probar): no se avisa ni se da por concedido.
    case unknown
}

/// Detecta el Acceso Completo al Disco. Va detrás de un protocolo para probar los casos sin tocar TCC.
public protocol DiskAccessDetecting: Sendable {
    func detect() -> DiskAccess
}

/// Sonda real y barata: abre en lectura (sin listar ni leer nada) la primera carpeta protegida por el Acceso
/// Completo al Disco que exista. TCC responde con `EPERM` si falta el permiso. Un fichero concreto como
/// `TCC.db` no sirve: puede no estar.
public struct FolderDiskAccessDetector: DiskAccessDetecting {
    public static let candidates = [
        "Library/Safari", "Library/Mail", "Library/Messages", "Library/Application Support/com.apple.TCC",
    ]

    public let home: String
    public let candidates: [String]

    public init(home: String = NSHomeDirectory(), candidates: [String] = FolderDiskAccessDetector.candidates) {
        self.home = home
        self.candidates = candidates
    }

    public func detect() -> DiskAccess {
        for relative in candidates {
            let fd = open(home + "/" + relative, O_RDONLY | O_DIRECTORY)
            if fd >= 0 {
                close(fd)
                return .granted
            }
            switch errno {
            case EPERM, EACCES: return .denied
            case ENOENT, ENOTDIR: continue
            default: return .unknown
            }
        }
        return .unknown
    }
}

/// Qué hacer con el aviso según la sonda y lo que se recuerda.
public enum DiskAccessAdvice: Sendable, Equatable {
    /// Nada que mostrar (concedido o sin forma de saberlo).
    case none
    /// Nunca se concedió: pedirlo.
    case ask
    /// La sonda dice que no, pero se concedió antes o el usuario dice que sí: reparar quitando y volviendo a
    /// añadir la app (macOS liga el permiso a la identidad de la app y la pierde si esta cambia).
    case repair
    /// La app lo tiene pero el ayudante `crewdeck` no lo hereda.
    case repairHelper
}

/// Lo que se recuerda entre arranques (UserDefaults) y la decisión de mostrar o no el aviso.
public struct DiskAccessMemory: @unchecked Sendable {
    public static let grantedKey = "crewdeck.fda.probeGranted"
    public static let claimedKey = "crewdeck.fda.userClaimed"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// La sonda dio concedido alguna vez.
    public var probeEverGranted: Bool { defaults.bool(forKey: Self.grantedKey) }
    /// El usuario pulsó «Ya lo he dado».
    public var userClaimedGranted: Bool { defaults.bool(forKey: Self.claimedKey) }

    public func claimGranted() { defaults.set(true, forKey: Self.claimedKey) }

    /// Anota el resultado de la sonda y devuelve qué mostrar. `helper` es la sonda del ayudante (`doctor`).
    public func advice(app: DiskAccess, helper: DiskAccess?) -> DiskAccessAdvice {
        switch app {
        case .granted:
            defaults.set(true, forKey: Self.grantedKey)
            return helper == .denied ? .repairHelper : .none
        case .denied:
            return probeEverGranted || userClaimedGranted ? .repair : .ask
        case .unknown:
            return .none
        }
    }

    public func forget() {
        defaults.removeObject(forKey: Self.grantedKey)
        defaults.removeObject(forKey: Self.claimedKey)
    }
}

public enum DiskAccessText {
    public static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    public static func title(_ advice: DiskAccessAdvice) -> String? {
        switch advice {
        case .none: return nil
        case .ask: return "Falta el Acceso Completo al Disco"
        case .repair: return "macOS no reconoce el Acceso Completo al Disco"
        case .repairHelper: return "El ayudante de Crewdeck no hereda el Acceso Completo al Disco"
        }
    }

    public static func steps(_ advice: DiskAccessAdvice) -> String? {
        switch advice {
        case .none:
            return nil
        case .ask:
            return "Sin él, los análisis se quedan cortos. Ajustes del Sistema → Privacidad y seguridad → Acceso total al disco: activa Crewdeck."
        case .repair:
            return "Aunque lo diste antes, macOS lo ha olvidado (pasa cuando cambia la firma de la app). Ajustes del Sistema → Privacidad y seguridad → Acceso total al disco: quita Crewdeck con − y vuélvelo a añadir con +; después reabre la app."
        case .repairHelper:
            return "La app tiene el permiso, pero el programa `crewdeck` que lanza no. Quita Crewdeck de Acceso total al disco con −, añádelo de nuevo con + y reabre la app."
        }
    }
}
