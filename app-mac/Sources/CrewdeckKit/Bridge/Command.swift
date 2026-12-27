import Foundation

/// Órdenes que la app lanza: siempre `crewdeck --json <cmd>` (I-03).
public enum Command: Sendable, Hashable {
    /// Texto literal que `software uninstall --apply` exige (contracts/v1.md §5.6).
    public static let uninstallPhrase = "DESINSTALAR"

    case status
    case analyze(path: String?)
    case clean(apply: Bool)
    case optimize(apply: Bool)
    case software
    /// Restos de una app (solo lectura). `app` es la ruta absoluta del `.app`.
    case softwareLeftovers(app: String)
    /// Manda a la Papelera el `.app` y los restos elegidos (`--apply --confirm DESINSTALAR`).
    case softwareUninstall(app: String, items: [String])
    case coreStatus(offline: Bool)
    case doctor

    /// `["--json", "status"]`, `["--json", "clean", "--apply"]`…
    public var arguments: [String] {
        switch self {
        case .status: return ["--json", "status"]
        case .analyze(let path):
            guard let path else { return ["--json", "analyze"] }
            // Una ruta que empieza por `-` pasaría por opción.
            return ["--json", "analyze", path.hasPrefix("-") ? "./" + path : path]
        case .clean(let apply): return ["--json", "clean"] + (apply ? ["--apply"] : [])
        case .optimize(let apply): return ["--json", "optimize"] + (apply ? ["--apply"] : [])
        case .software: return ["--json", "software"]
        case .softwareLeftovers(let app): return ["--json", "software", "leftovers", app]
        case .softwareUninstall(let app, let items):
            return ["--json", "software", "uninstall", app]
                + (items.isEmpty ? [] : ["--items"] + items) + ["--apply", "--confirm", Self.uninstallPhrase, "--finder-auth"]
        case .coreStatus(let offline): return ["--json", "core", "status"] + (offline ? ["--offline"] : [])
        case .doctor: return ["--json", "doctor"]
        }
    }

    /// Vigilante propio = tope del CLI + 60 s (I-05).
    public var watchdog: Duration {
        switch self {
        case .status: return .seconds(90)
        case .analyze: return .seconds(660)
        case .clean: return .seconds(1260)
        case .optimize: return .seconds(660)
        case .software: return .seconds(180)
        case .softwareLeftovers: return .seconds(120)
        case .softwareUninstall: return .seconds(600)
        case .coreStatus, .doctor: return .seconds(120)
        }
    }

    /// `clean` y `optimize` con `--apply`: lo único que modifica el Mac (I-06).
    public var isDestructive: Bool {
        switch self {
        case .clean(let apply), .optimize(let apply): return apply
        case .softwareUninstall: return true
        default: return false
        }
    }

    /// `kind` del envoltorio de éxito.
    public var expectedKind: String {
        switch self {
        case .status: return "status"
        case .analyze: return "analyze"
        case .clean: return "clean"
        case .optimize: return "optimize"
        case .software: return "software"
        case .softwareLeftovers: return "software_leftovers"
        case .softwareUninstall: return "software_uninstall"
        case .coreStatus: return "core_status"
        case .doctor: return "doctor"
        }
    }

    /// `--apply` pedido (informe válido también con código 3).
    var isApply: Bool { isDestructive }
}
