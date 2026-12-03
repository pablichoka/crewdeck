import Foundation

/// Órdenes que la app lanza: siempre `crewdeck --json <cmd>` (I-03).
public enum Command: Sendable, Hashable {
    case status
    case analyze(path: String?)
    case clean(apply: Bool)
    case optimize(apply: Bool)
    case software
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
        case .coreStatus, .doctor: return .seconds(120)
        }
    }

    /// `clean` y `optimize` con `--apply`: lo único que modifica el Mac (I-06).
    public var isDestructive: Bool {
        switch self {
        case .clean(let apply), .optimize(let apply): return apply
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
        case .coreStatus: return "core_status"
        case .doctor: return "doctor"
        }
    }

    /// `--apply` pedido (informe válido también con código 3).
    var isApply: Bool { isDestructive }
}
