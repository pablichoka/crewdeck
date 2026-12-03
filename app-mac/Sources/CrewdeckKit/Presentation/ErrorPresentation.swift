import Foundation

/// Cómo se muestra un error o un aviso (tabla de 3.10). Función pura, sin SwiftUI.
public struct Presentacion: Sendable, Equatable {
    public enum Severity: Sendable, Equatable { case info, warning, danger }
    public enum Style: Sendable, Equatable {
        case banner
        /// Pantalla completa (falta Mole, root, `crewdeck` no encontrado).
        case fullScreen
    }

    public var style: Style
    public var severity: Severity
    public var title: String?
    public var message: String
    /// Orden o pista adicional (p. ej. `crewdeck core update --from <carpeta>`).
    public var hint: String?
    public var canRetry = false
    public var canCopyDetail = false
    /// Ofrece el enlace a Diagnóstico.
    public var linksToDiagnostico = false

    public init(
        style: Style, severity: Severity, title: String? = nil, message: String, hint: String? = nil,
        canRetry: Bool = false, canCopyDetail: Bool = false, linksToDiagnostico: Bool = false
    ) {
        self.style = style
        self.severity = severity
        self.title = title
        self.message = message
        self.hint = hint
        self.canRetry = canRetry
        self.canCopyDetail = canCopyDetail
        self.linksToDiagnostico = linksToDiagnostico
    }
}

public enum ErrorPresentation {
    public static let missingMoleCommand = "crewdeck core update --from <carpeta>"
    public static let noPrivilegesNotice =
        "No se pudo hacer nada sin permisos de administrador. Crewdeck nunca usa sudo."

    /// Error del puente. `command` solo afina el texto de «no disponible» en `clean` y `optimize`.
    public static func make(_ error: BridgeError, for command: Command? = nil) -> Presentacion {
        switch error {
        case .binaryNotFound(let searched):
            return Presentacion(
                style: .fullScreen, severity: .danger, title: "No se encuentra crewdeck",
                message: "Crewdeck no encontró el programa crewdeck. Rutas buscadas:",
                hint: searched.joined(separator: "\n"), canCopyDetail: true)
        case .launchFailed(let detail):
            return Presentacion(
                style: .banner, severity: .danger, message: "No se pudo ejecutar crewdeck: \(detail)",
                canRetry: true, canCopyDetail: true)
        case .cancelled:
            return Presentacion(style: .banner, severity: .info, message: "Operación cancelada.")
        case .watchdogTimeout(let seconds):
            return Presentacion(
                style: .banner, severity: .danger, message: "Crewdeck no respondió en \(seconds) s.",
                canRetry: true, canCopyDetail: true)
        case .undecodable(let detail):
            return Presentacion(
                style: .banner, severity: .danger, message: incompatible, hint: detail, canCopyDetail: true)
        case .incompatibleSchema(let version):
            return Presentacion(
                style: .banner, severity: .danger, message: incompatible, hint: "schema_version \(version)",
                canCopyDetail: true)
        case .cli(let kind, let message, _):
            return make(body: ErrorBody(kind: kind, message: message), for: command)
        }
    }

    /// Envoltorio de error del CLI (`error.kind`).
    public static func make(body: ErrorBody, for command: Command? = nil) -> Presentacion {
        switch body.kind {
        case "needs_privileges":
            return Presentacion(style: .banner, severity: .warning, message: noPrivilegesNotice)
        case "unsupported_on_platform", "not_implemented":
            let updatable: Bool
            switch command {
            case .clean?, .optimize?: updatable = true
            default: updatable = false
            }
            return Presentacion(
                style: .banner, severity: .info, message: body.message,
                hint: updatable ? "Actualiza Mole con `crewdeck core update`" : nil)
        case "backend_failed":
            return Presentacion(
                style: .banner, severity: .danger, message: body.message, canRetry: true, canCopyDetail: true)
        case "internal":
            return Presentacion(style: .banner, severity: .danger, message: body.message, canCopyDetail: true)
        case "backend_unavailable":
            return Presentacion(
                style: .fullScreen, severity: .danger, title: "Falta Mole", message: body.message,
                hint: missingMoleCommand, linksToDiagnostico: true)
        case "run_as_root":
            return Presentacion(
                style: .fullScreen, severity: .danger, title: "No abras Crewdeck como root",
                message: "No abras Crewdeck como root: ábrelo con tu usuario.")
        case "usage":
            return Presentacion(
                style: .banner, severity: .danger, message: "Error interno de Crewdeck (uso)", hint: body.message,
                canCopyDetail: true)
        default:
            return Presentacion(style: .banner, severity: .danger, message: body.message, canCopyDetail: true)
        }
    }

    /// Informe que llega con código distinto de 0 (3 con `--apply`; 8 y 9 de `doctor`); `nil` con 0.
    public static func notice(forReportExitCode code: Int32) -> Presentacion? {
        switch code {
        case 3:
            return Presentacion(style: .banner, severity: .warning, message: noPrivilegesNotice)
        case 8:
            return Presentacion(style: .banner, severity: .warning, message: "El diagnóstico encontró avisos.")
        case 9:
            return Presentacion(style: .banner, severity: .danger, message: "El diagnóstico encontró errores.")
        default:
            return nil
        }
    }

    private static let incompatible = "La versión de crewdeck no es compatible con esta app."
}
