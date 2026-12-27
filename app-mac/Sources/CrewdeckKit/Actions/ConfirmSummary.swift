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
        let apply = report.items.filter { $0.status == .pending && (!$0.needsPrivileges || AdminTask.isOffered($0)) }
        let total = report.totalBytes ?? apply.compactMap(\.bytes).reduce(0, +)
        return ConfirmSummary(
            title: "¿Limpiar \(Bytes.format(total))?",
            rows: apply.map {
                Row(
                    id: $0.id, title: Labels.name(for: $0), size: $0.bytes.map(Bytes.format),
                    detail: AdminTask.isOffered($0) ? ActionDetail.asksPasswordText : count($0.count))
            },
            total: Bytes.format(total),
            skippedHeading: skippedHeading(report.items),
            skipped: skippedRows(report.items),
            age: age(of: previewAt, now: now),
            warning: "No se puede deshacer. Mole vuelve a calcular al limpiar: puede variar un poco.",
            confirmLabel: "Limpiar \(Bytes.format(total))")
    }

    // MARK: Mecánico

    public static func optimize(_ report: ActionReport, previewAt: Date?, now: Date) -> ConfirmSummary {
        let apply = report.items.filter { OptimizeGrouping.kind(of: $0) == .willApply || AdminTask.isOffered($0) }
        let noun = apply.count == 1 ? "1 tarea" : "\(apply.count) tareas"
        return ConfirmSummary(
            title: "¿Aplicar \(noun)?",
            rows: apply.map {
                Row(
                    id: $0.id, title: Labels.name(for: $0), size: nil,
                    detail: AdminTask.isOffered($0) ? ActionDetail.asksPasswordText : nil)
            },
            total: nil,
            skippedHeading: skippedHeading(report.items),
            skipped: skippedRows(report.items),
            age: age(of: previewAt, now: now),
            warning: "Mole vuelve a calcular al aplicar: puede variar un poco.",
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

    // MARK: Instantáneas locales (Médico)

    public static func snapshots(_ dates: [String]) -> ConfirmSummary {
        let noun = dates.count == 1 ? "1 instantánea" : "\(dates.count) instantáneas"
        return ConfirmSummary(
            title: "¿Borrar las instantáneas locales?",
            rows: dates.map { Row(id: $0, title: snapshotTitle($0), size: nil, detail: nil) },
            total: nil, skippedHeading: nil, skipped: [], age: nil,
            warning: "No se puede deshacer. La copia del disco externo no se toca; el resto de lo purgable lo gestiona macOS.",
            confirmLabel: "Borrar \(noun)")
    }

    /// `2026-12-17-113107` → `17/12/2026 · 11:31`; lo que no tenga esa forma se deja igual.
    static func snapshotTitle(_ date: String) -> String {
        let p = date.split(separator: "-").map(String.init)
        guard p.count == 4, p[3].count == 6 else { return date }
        return "\(p[2])/\(p[1])/\(p[0]) · \(p[3].prefix(2)):\(p[3].dropFirst(2).prefix(2))"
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
        items.filter { ($0.needsPrivileges || $0.detail == detailNeedsPrivileges) && !AdminTask.isOffered($0) }
            .map { Row(id: $0.id, title: Labels.name(for: $0), size: nil, detail: ActionDetail.needsPrivilegesText) }
    }

    private static func skippedHeading(_ items: [ActionItem]) -> String? {
        skippedRows(items).isEmpty ? nil : "No se hará"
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
