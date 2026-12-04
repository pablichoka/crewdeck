import AppKit
import CrewdeckKit
import Foundation
import Observation

/// Modelo de Diagnóstico (3.7): `doctor --json` y `core status --json --offline`. Los códigos 8 y 9 de
/// `doctor` traen informe y se muestran como informe normal con el resumen en aviso o peligro.
@Observable @MainActor
public final class DiagnosticoModel {
    public let runner: any CrewdeckRunning
    /// Guía de primer arranque, reabrible desde la pantalla.
    public let onboarding: OnboardingModel

    public private(set) var report: DoctorReport?
    /// 0, 8 o 9.
    public private(set) var reportExitCode: Int32 = 0
    public private(set) var doctorError: Presentacion?
    public private(set) var core: CoreStatus?
    public private(set) var coreError: Presentacion?
    public private(set) var isLoading = false
    public var showOnboarding = false
    /// Caché de disco: «Borrar caché».
    @ObservationIgnored public var cache: ResultCache?
    public private(set) var cacheBytes = 0
    public private(set) var cacheMessage: String?

    public func refreshCacheSize() { cacheBytes = cache?.totalBytes ?? 0 }

    public func clearCache() {
        let removed = cache?.clear() ?? 0
        cacheBytes = cache?.totalBytes ?? 0
        cacheMessage = removed == 0 ? "No había nada guardado" : "Caché borrada (\(removed) \(removed == 1 ? "fichero" : "ficheros"))"
    }

    private let copy: @MainActor (String) -> Void

    public init(runner: any CrewdeckRunning) {
        self.runner = runner
        onboarding = OnboardingModel(runner: runner)
        copy = DiagnosticoModel.copyToPasteboard
    }

    public init(runner: any CrewdeckRunning, onboarding: OnboardingModel, copy: @escaping @MainActor (String) -> Void) {
        self.runner = runner
        self.onboarding = onboarding
        self.copy = copy
    }

    private static let copyToPasteboard: @MainActor (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Repite la lectura de la pantalla (⌘R): las dos órdenes a la vez.
    public func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        onboarding.checkAccess()
        async let doctor = load(.doctor, as: DoctorReport.self)
        async let status = load(.coreStatus(offline: true), as: CoreStatus.self)
        switch await doctor {
        case .success(let outcome):
            report = outcome.data
            reportExitCode = outcome.exitCode
            doctorError = nil
            onboarding.applyHelper(outcome.data)
        case .failure(let error):
            report = nil
            doctorError = ErrorPresentation.make(error, for: .doctor)
        }
        switch await status {
        case .success(let outcome):
            core = outcome.data
            coreError = nil
        case .failure(let error):
            core = nil
            coreError = ErrorPresentation.make(error, for: .coreStatus(offline: true))
        }
    }

    private func load<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async -> Result<
        Outcome<T>, BridgeError
    > {
        do {
            return .success(try await runner.run(command, as: type))
        } catch let error as BridgeError {
            return .failure(error)
        } catch {
            return .failure(.launchFailed("\(error)"))
        }
    }

    /// Estado del resumen: error si hay errores, aviso si hay avisos, bien en otro caso.
    public enum Health: Sendable, Equatable { case ok, warning, error }

    public var health: Health? {
        guard let summary = report?.summary else { return nil }
        if summary.error > 0 { return .error }
        if summary.warn > 0 { return .warning }
        return .ok
    }

    /// Aviso de las salidas 8 y 9 (`El diagnóstico encontró avisos`).
    public var exitNotice: Presentacion? { ErrorPresentation.notice(forReportExitCode: reportExitCode) }

    /// Informe en texto plano para «Copiar informe».
    public var reportText: String {
        var lines = ["Crewdeck: informe de diagnóstico"]
        if let summary = report?.summary {
            lines.append(
                "Resumen: \(summary.ok) bien, \(summary.warn) avisos, \(summary.error) errores, \(summary.skipped) omitidas")
        }
        for check in report?.checks ?? [] {
            var line = "[\(Self.statusText(check.status))] \(check.id)"
            if let detail = check.detail { line += ": \(detail)" }
            lines.append(line)
            if let hint = check.hint { lines.append("    Pista: \(hint)") }
        }
        if let error = doctorError { lines.append("doctor: \(error.message)") }
        lines.append("")
        lines.append(contentsOf: moleLines)
        return lines.joined(separator: "\n")
    }

    /// Versión de Mole instalada, la anterior y el origen.
    public var moleLines: [String] {
        guard let core else {
            return ["Mole: \(coreError?.message ?? "sin datos")"]
        }
        var lines = ["Plataforma: \(core.platform.os) \(core.platform.arch)"]
        if let installed = core.installed {
            lines.append("Mole instalado: \(installed.moleVersion) (paquete \(installed.version), firma \(installed.signature))")
        } else {
            lines.append("Mole instalado: no (\(ErrorPresentation.missingMoleCommand))")
        }
        if let previous = core.previous { lines.append("Mole anterior: \(previous.moleVersion) (paquete \(previous.version))") }
        if let source = core.source { lines.append("Origen: \(source.location) (\(source.kind), \(source.from))") }
        return lines
    }

    public func copyReport() {
        copy(reportText)
    }

    public static func statusText(_ status: CheckStatus) -> String {
        switch status {
        case .ok: return "bien"
        case .warn: return "aviso"
        case .error: return "error"
        case .skipped: return "omitida"
        }
    }
}
