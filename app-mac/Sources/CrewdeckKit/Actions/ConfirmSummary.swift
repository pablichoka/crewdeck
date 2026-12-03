import Foundation

/// Contenido de la hoja de confirmación (3.9): título, filas con tamaño, total, lo omitido por
/// privilegios, antigüedad de la vista previa y el aviso honesto del contrato. Función pura de la vista previa.
public struct ConfirmSummary: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let size: String?
        public let detail: String?
    }

    /// Una vista previa con más de 30 minutos se avisa en la hoja (3.7).
    public static let staleAfter: TimeInterval = 30 * 60

    public let title: String
    public let rows: [Row]
    public let total: String?
    public let skippedHeading: String?
    public let skipped: [Row]
    public let age: String?
    public let warning: String
    public let confirmLabel: String

    // MARK: Barrendero

    public static func clean(_ report: ActionReport, previewAt: Date?, now: Date) -> ConfirmSummary {
        let apply = report.items.filter { $0.status == .pending && !$0.needsPrivileges }
        let total = report.totalBytes ?? apply.compactMap(\.bytes).reduce(0, +)
        return ConfirmSummary(
            title: "¿Limpiar \(Bytes.format(total))?",
            rows: apply.map { Row(id: $0.id, title: Labels.name(for: $0), size: $0.bytes.map(Bytes.format), detail: count($0.count)) },
            total: Bytes.format(total),
            skippedHeading: skippedHeading(report.items),
            skipped: skippedRows(report.items),
            age: age(of: previewAt, now: now),
            warning: "Al limpiar, Mole vuelve a calcular todo y puede borrar un poco más o menos que esta vista previa. No se puede deshacer.",
            confirmLabel: "Limpiar \(Bytes.format(total))")
    }

    // MARK: Mecánico

    public static func optimize(_ report: ActionReport, previewAt: Date?, now: Date) -> ConfirmSummary {
        let apply = report.items.filter { OptimizeGrouping.kind(of: $0) == .willApply }
        let noun = apply.count == 1 ? "1 tarea" : "\(apply.count) tareas"
        return ConfirmSummary(
            title: "¿Aplicar \(noun)?",
            rows: apply.map { Row(id: $0.id, title: Labels.name(for: $0), size: nil, detail: nil) },
            total: nil,
            skippedHeading: skippedHeading(report.items),
            skipped: skippedRows(report.items),
            age: age(of: previewAt, now: now),
            warning: "Al aplicar, Mole vuelve a calcular las tareas y el resultado puede diferir un poco de esta vista previa.",
            confirmLabel: "Aplicar \(noun)")
    }

    // MARK: Papelera (Cartógrafo)

    public static func trash(_ items: [(path: String, size: Int)], home: String) -> ConfirmSummary {
        let total = items.reduce(0) { $0 + $1.size }
        let noun = items.count == 1 ? "1 elemento" : "\(items.count) elementos"
        return ConfirmSummary(
            title: "¿Mover a la Papelera?",
            rows: items.map {
                Row(id: $0.path, title: ($0.path as NSString).lastPathComponent, size: Bytes.format($0.size), detail: shortPath($0.path, home: home))
            },
            total: "\(noun) · \(Bytes.format(total))",
            skippedHeading: nil, skipped: [], age: nil,
            warning: "Se pueden recuperar desde la Papelera.",
            confirmLabel: "Mover a la Papelera")
    }

    // MARK: Piezas

    static func count(_ n: Int?) -> String? {
        guard let n else { return nil }
        return n == 1 ? "1 elemento" : "\(n) elementos"
    }

    static func shortPath(_ path: String, home: String) -> String {
        path == home ? "~" : (path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path)
    }

    private static func skippedRows(_ items: [ActionItem]) -> [Row] {
        items.filter { $0.needsPrivileges || $0.detail == detailNeedsPrivileges }
            .map { Row(id: $0.id, title: Labels.name(for: $0), size: nil, detail: ActionDetail.needsPrivilegesText) }
    }

    private static func skippedHeading(_ items: [ActionItem]) -> String? {
        skippedRows(items).isEmpty ? nil : "No se hará (necesita permisos de administrador)"
    }

    public static func age(of previewAt: Date?, now: Date) -> String? {
        guard let previewAt else { return nil }
        let seconds = max(0, Int(now.timeIntervalSince(previewAt)))
        let ago: String
        switch seconds {
        case ..<60: ago = "hace un momento"
        case ..<3600: ago = "hace \(seconds / 60) min"
        default: ago = "hace \(seconds / 3600) h \(seconds % 3600 / 60) min"
        }
        let base = "Vista previa de \(ago)."
        return TimeInterval(seconds) > staleAfter
            ? base + " Tiene más de 30 minutos: lo que hay en tu Mac puede haber cambiado." : base
    }
}
