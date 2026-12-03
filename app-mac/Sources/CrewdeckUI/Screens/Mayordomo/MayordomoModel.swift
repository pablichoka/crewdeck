import CrewdeckKit
import Foundation
import Observation

/// Modelo de `MayordomoScreen` (`software`, 3.7). En macOS es solo lectura.
@Observable @MainActor
public final class MayordomoModel {
    public enum Sort: Equatable { case size, name }
    public enum Phase: Equatable { case idle, loading, loaded }

    public let runner: any CrewdeckRunning

    public private(set) var report: SoftwareReport?
    public private(set) var phase: Phase = .idle
    public private(set) var error: Presentacion?
    public private(set) var notice: Presentacion?
    public private(set) var loadedAt: Date?
    public var sort: Sort = .size
    public var query = ""
    /// «Abrir el desinstalador en Terminal…» (I-08).
    public var terminal = TerminalAction()
    /// Solo para las capturas: `id` de la fila cuya burbuja se muestra sin ratón.
    public var forcedHoverID: String?
    /// Solo para las capturas: `ImageRenderer` no dibuja `ScrollView` ni `TextField`.
    public var staticRender = false

    public init(runner: any CrewdeckRunning) {
        self.runner = runner
    }

    public var total: Int? { report?.totalBytes }

    /// Filas filtradas por nombre (sin distinguir mayúsculas ni acentos) y ordenadas.
    /// Por tamaño: de mayor a menor y los `null` al final; el nombre desempata.
    public var visible: [SoftwareItem] {
        let needle = Self.fold(query.trimmingCharacters(in: .whitespaces))
        let items = (report?.items ?? []).filter { needle.isEmpty || Self.fold($0.name).contains(needle) }
        switch sort {
        case .name:
            return items.sorted { Self.fold($0.name) < Self.fold($1.name) }
        case .size:
            return items.sorted { a, b in
                switch (a.sizeBytes, b.sizeBytes) {
                case (let x?, let y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return Self.fold(a.name) < Self.fold(b.name)
                }
            }
        }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_ES"))
    }

    /// Carga la lista una vez; `refresh()` la repite.
    public func loadIfNeeded() async {
        if report == nil { await refresh() }
    }

    /// Repite la lectura de la pantalla (⌘R).
    public func refresh() async {
        guard phase != .loading else { return }
        phase = .loading
        defer { phase = .loaded }
        do {
            let outcome = try await runner.run(.software, as: SoftwareReport.self)
            report = outcome.data
            loadedAt = Date()
            error = nil
            notice = ErrorPresentation.notice(forReportExitCode: outcome.exitCode)
        } catch let bridge as BridgeError {
            error = ErrorPresentation.make(bridge, for: .software)
        } catch {
            self.error = ErrorPresentation.make(.launchFailed("\(error)"), for: .software)
        }
    }

    /// «Último uso» (`last_used` es época Unix; `null` → no se pinta).
    public static func lastUsedText(_ epoch: Int?) -> String? {
        guard let epoch, epoch > 0 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "d MMM y"
        return "Último uso: " + formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }
}
