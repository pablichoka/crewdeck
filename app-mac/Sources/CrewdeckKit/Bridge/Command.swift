import Foundation

/// Órdenes que la app lanza: siempre `crewdeck --json <cmd>` (I-03).
public enum Command: Sendable, Hashable {
    /// Texto literal que `software uninstall --apply` exige (contracts/v1.md §5.6).
    public static let uninstallPhrase = "DESINSTALAR"
    public static let snapshotsPhrase = "BORRAR"

    case status
    case analyze(path: String?)
    /// `admin`: tareas que piden contraseña (solo con `apply`).
    case clean(apply: Bool, admin: [String] = [])
    case optimize(apply: Bool, admin: [String] = [])
    case software
    /// Restos de una app (solo lectura). `app` es la ruta absoluta del `.app`.
    case softwareLeftovers(app: String)
    /// Manda a la Papelera el `.app` y los restos elegidos (`--apply --confirm DESINSTALAR`).
    case softwareUninstall(app: String, items: [String])
    /// Instantáneas locales: sin fechas las lista; con fechas las borra (`--apply --confirm BORRAR`).
    case snapshots(delete: [String])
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
        case .clean(let apply, let admin):
            return ["--json", "clean"] + (apply ? ["--apply"] : []) + (admin.isEmpty ? [] : ["--admin"] + admin)
        case .optimize(let apply, let admin):
            return ["--json", "optimize"] + (apply ? ["--apply"] : []) + (admin.isEmpty ? [] : ["--admin"] + admin)
        case .software: return ["--json", "software"]
        case .softwareLeftovers(let app): return ["--json", "software", "leftovers", app]
        case .softwareUninstall(let app, let items):
            return ["--json", "software", "uninstall", app]
                + (items.isEmpty ? [] : ["--items"] + items) + ["--apply", "--confirm", Self.uninstallPhrase, "--finder-auth"]
        case .snapshots(let dates):
            return ["--json", "snapshots"] + (dates.isEmpty ? [] : dates + ["--apply", "--confirm", Self.snapshotsPhrase])
        case .coreStatus(let offline): return ["--json", "core", "status"] + (offline ? ["--offline"] : [])
        case .doctor: return ["--json", "doctor"]
        }
    }

    /// Vigilante propio = tope del CLI + 60 s (I-05).
    public var watchdog: Duration {
        switch self {
        case .status: return .seconds(90)
        case .analyze: return .seconds(660)
        // Con tareas de administrador hay que sumar el tope del diálogo (930 s, `privileged.rs`).
        case .clean(_, let admin): return .seconds(admin.isEmpty ? 1260 : 2190)
        case .optimize(_, let admin): return .seconds(admin.isEmpty ? 660 : 1590)
        case .software: return .seconds(180)
        case .softwareLeftovers: return .seconds(120)
        case .softwareUninstall: return .seconds(600)
        case .snapshots: return .seconds(300)
        case .coreStatus, .doctor: return .seconds(120)
        }
    }

    /// `clean` y `optimize` con `--apply`: lo único que modifica el Mac (I-06).
    public var isDestructive: Bool {
        switch self {
        case .clean(let apply, _), .optimize(let apply, _): return apply
        case .softwareUninstall: return true
        case .snapshots(let dates): return !dates.isEmpty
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
        case .snapshots: return "snapshots"
        case .coreStatus: return "core_status"
        case .doctor: return "doctor"
        }
    }

    /// `--apply` pedido (informe válido también con código 3).
    var isApply: Bool { isDestructive }
}
