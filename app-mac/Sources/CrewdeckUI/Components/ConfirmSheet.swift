import CrewdeckKit
import SwiftUI

/// Hoja de confirmación de acciones destructivas (3.9), genérica: título, filas con tamaño, total,
/// lo omitido por privilegios, antigüedad de la vista previa, aviso y botones.
/// «Cancelar» es el botón por defecto (Intro, Esc y foco inicial); la acción va en color peligro y
/// nunca es la por defecto, así que Intro no la dispara.
public struct ConfirmSheet: View {
    public enum Choice: Sendable { case cancel, confirm }
    public enum Key: Sendable { case returnKey, escape }

    /// Qué botón responde a cada tecla: siempre «Cancelar»; la acción en peligro no tiene atajo.
    public static func choice(for key: Key) -> Choice { .cancel }
    /// Botón con el foco al abrir la hoja.
    public static let initialFocus: Choice = .cancel
    public static let width: CGFloat = 520

    let summary: ConfirmSummary
    let accent: Color
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @FocusState private var focus: Choice?

    public init(summary: ConfirmSummary, accent: Color, onConfirm: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.summary = summary
        self.accent = accent
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(summary.title)
                .font(Typography.ui(20, semibold: true))
                .foregroundStyle(Theme.text)
            if let age = summary.age {
                Text(age).font(Typography.secondary).foregroundStyle(Theme.muted)
            }
            list(summary.rows)
            if let total = summary.total {
                HStack {
                    Text("Total").font(Typography.secondary).foregroundStyle(Theme.muted)
                    Spacer()
                    Text(total).font(Typography.mono(14, semibold: true)).foregroundStyle(Theme.text)
                }
            }
            if let heading = summary.skippedHeading, !summary.skipped.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(heading).font(Typography.ui(13, semibold: true)).foregroundStyle(Theme.warning)
                    list(summary.skipped, locked: true)
                }
            }
            Text(summary.warning)
                .font(Typography.secondary)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Spacer()
                Button("Cancelar", action: onCancel)
                    .buttonStyle(CrewButtonStyle(accent: accent))
                    .keyboardShortcut(.defaultAction)
                    .focused($focus, equals: .cancel)
                Button(summary.confirmLabel, action: onConfirm)
                    .buttonStyle(CrewButtonStyle(accent: Theme.danger, destructive: true))
            }
        }
        .padding(24)
        .frame(width: Self.width)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .defaultFocus($focus, Self.initialFocus)
        .onExitCommand { respond(to: .escape) }
        .onAppear { focus = Self.initialFocus }
    }

    func respond(to key: Key) {
        switch Self.choice(for: key) {
        case .cancel: onCancel()
        case .confirm: onConfirm()
        }
    }

    /// Alto máximo de la lista; se corta en fila entera y el resto se resume en «+N más».
    static let listBudget: CGFloat = 240
    static let moreHeight: CGFloat = 24

    private static func rowHeight(_ row: ConfirmSummary.Row) -> CGFloat { row.detail == nil ? 30 : 44 }

    /// Filas que caben enteras en `listBudget` (con hueco para el indicador si queda alguna fuera).
    static func visibleCount(_ rows: [ConfirmSummary.Row]) -> Int {
        let total = rows.reduce(CGFloat(0)) { $0 + rowHeight($1) }
        if total <= listBudget { return rows.count }
        var used = moreHeight
        var count = 0
        for row in rows {
            used += rowHeight(row)
            if used > listBudget { break }
            count += 1
        }
        return count
    }

    private func list(_ rows: [ConfirmSummary.Row], locked: Bool = false) -> some View {
        let shown = Self.visibleCount(rows)
        return VStack(spacing: 0) {
            ForEach(rows.prefix(shown)) { row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if locked { Image(systemName: "lock").foregroundStyle(Theme.warning).font(.system(size: 12)) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(Typography.body).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                        if let detail = row.detail {
                            Text(detail).font(Typography.mono(11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 8)
                    if let size = row.size { Text(size).font(Typography.figure).foregroundStyle(Theme.text) }
                }
                .frame(height: Self.rowHeight(row))
            }
            if shown < rows.count {
                Text("+\(rows.count - shown) más")
                    .font(Typography.secondary)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: Self.moreHeight, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
