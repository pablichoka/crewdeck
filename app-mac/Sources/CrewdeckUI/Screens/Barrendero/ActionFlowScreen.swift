import CrewdeckKit
import SwiftUI

/// Fila de un elemento de `clean` u `optimize`: icono de estado, nombre en español (I-10), detalle,
/// número de elementos y tamaño. Las de `needs_privileges` llevan candado y el motivo (3.7).
struct ActionItemRow: View {
    let item: ActionItem
    /// `true` en el informe de `--apply`: se pinta el resultado (`done`, `failed`, `skipped`).
    let isResult: Bool
    let accent: Color
    /// `false` en la vista previa agrupada del Mecánico: el título del grupo ya dice el resultado previsto.
    var showDetail = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            icon.frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(Labels.name(for: item)).font(Typography.body).foregroundStyle(Theme.text).lineLimit(1)
                if let detail = detailText, showDetail || locked {
                    Text(detail).font(Typography.secondary).foregroundStyle(detailColor).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if let count = item.count {
                Text(count == 1 ? "1 elemento" : "\(count) elementos")
                    .font(Typography.secondary).foregroundStyle(Theme.muted)
            }
            if let bytes = item.bytes {
                Text(Bytes.format(bytes)).font(Typography.figure).foregroundStyle(Theme.text)
                    .frame(minWidth: 96, alignment: .trailing)
            }
            if isResult { statusChip }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private var locked: Bool { item.needsPrivileges || item.detail == detailNeedsPrivileges }

    private var detailText: String? {
        if AdminTask.isOffered(item) { return ActionDetail.asksPasswordText }
        if locked { return ActionDetail.needsPrivilegesText }
        return ActionDetail.text(item.detail)
    }

    private var detailColor: Color { isResult && item.status == .failed ? Theme.danger : Theme.muted }

    @ViewBuilder private var icon: some View {
        if locked {
            Image(systemName: "lock").foregroundStyle(Theme.warning).font(.system(size: 13))
        } else if isResult {
            switch item.status {
            case .done: Image(systemName: "checkmark").foregroundStyle(Theme.ok).font(.system(size: 13, weight: .bold))
            case .failed: Image(systemName: "xmark").foregroundStyle(Theme.danger).font(.system(size: 13, weight: .bold))
            default: Image(systemName: "minus").foregroundStyle(Theme.muted).font(.system(size: 13))
            }
        } else {
            Circle().fill(accent).frame(width: 7, height: 7)
        }
    }

    private var statusChip: some View {
        let (text, color): (String, Color) = switch item.status {
        case .done: ("Hecho", Theme.ok)
        case .failed: ("Falló", Theme.danger)
        case .skipped: ("Omitida", Theme.muted)
        case .pending: ("Pendiente", Theme.muted)
        }
        return Text(text).font(Typography.label).foregroundStyle(color).frame(minWidth: 82, alignment: .trailing)
    }
}

/// Lista con borde de filas de acción.
struct ActionList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Esqueleto común del Barrendero y el Mecánico: cabecera con monigote, vista previa con «Cancelar»,
/// hoja de confirmación, `--apply` sin «Cancelar» e informe (3.7, 3.9, 3.10).
struct ActionFlowScreen<Preview: View, Result: View>: View {
    let route: Route
    let flow: DestructiveFlow
    let idleText: String
    let startLabel: String
    let previewTitle: String
    let previewEstimate: String
    let applyTitle: String
    let applyEstimate: String
    let applyLabel: String
    @ViewBuilder let preview: Preview
    @ViewBuilder let result: Result
    let onRefresh: () -> Void

    private var accent: Color { route.accent }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.background)
            .task { await flow.autoload() }
            .sheet(
                isPresented: Binding(get: { flow.isConfirming }, set: { if !$0 { flow.dismissSheet() } })
            ) {
                if let summary = flow.summary {
                    ConfirmSheet(
                        summary: summary, accent: accent,
                        onConfirm: { Task { await flow.confirmApply() } }, onCancel: { flow.dismissSheet() })
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let error = flow.error, error.style == .fullScreen {
            fullScreen(error)
        } else {
            ScreenScroll {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if let error = flow.error { ErrorBanner(error, onRetry: { Task { await flow.retry() } }) }
                    if let notice = flow.notice { ErrorBanner(notice) }
                    if flow.previewFromCache && flow.phase == .previewed {
                        ErrorBanner(
                            Presentacion(
                                style: .banner, severity: .info,
                                message:
                                    "Resultado guardado: revisa de nuevo para aplicarlo."))
                    }
                    body(for: flow.phase)
                }
                .padding(28)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Monigote(id: route.rawValue, accent: accent, size: Monigote.headerSize)
            Text(route.title).font(Typography.screenTitle).foregroundStyle(accent).neonGlow(accent)
            Spacer()
            if flow.phase == .previewed || flow.phase == .reported {
                IconButton(title: "Revisar de nuevo (⌘R)", symbol: "arrow.clockwise", accent: accent, action: onRefresh)
            }
            if flow.phase == .previewed {
                Button(applyLabel) { flow.requestApply() }
                    .buttonStyle(CrewButtonStyle(accent: Theme.danger, destructive: true))
                    .disabled(!flow.canApply)
                    .opacity(flow.canApply ? 1 : 0.4)
            }
        }
    }

    @ViewBuilder private func body(for phase: DestructiveFlow.Phase) -> some View {
        switch phase {
        case .idle:
            VStack(alignment: .leading, spacing: 14) {
                Text(route.summary).font(Typography.body).foregroundStyle(Theme.text)
                HStack(spacing: 8) {
                    Label("Primero revisa; no borra nada", systemImage: "eye")
                        .font(Typography.secondary).foregroundStyle(Theme.muted)
                    InfoTip(idleText)
                }
                Button(startLabel, action: onRefresh).buttonStyle(CrewButtonStyle(accent: accent))
            }
            .padding(.top, 4)
        case .previewing where flow.preview != nil:
            // Lo anterior sigue a la vista mientras se recalcula; aplicar espera a lo nuevo.
            UpdatingLine(since: flow.since) { Task { await flow.cancelPreview() } }
            preview
        case .previewing:
            TickingProgressPanel(
                title: previewTitle, start: flow.since ?? Date(), estimate: previewEstimate, accent: accent,
                onCancel: flow.canCancel ? { Task { await flow.cancelPreview() } } : nil)
        case .previewed:
            preview
        case .applying:
            // Sin «Cancelar»: una vez en marcha `--apply`, no se interrumpe (I-06).
            TickingProgressPanel(title: applyTitle, start: flow.since ?? Date(), estimate: applyEstimate, accent: accent)
        case .reported:
            result
        }
    }

    @ViewBuilder private func fullScreen(_ error: Presentacion) -> some View {
        if error.linksToDiagnostico {
            MissingMole()
        } else {
            VStack(spacing: 12) {
                Text(error.title ?? "Error").font(Typography.screenTitle).foregroundStyle(Theme.text)
                Text(error.message).font(Typography.body).foregroundStyle(Theme.muted)
                if let hint = error.hint {
                    Text(hint).font(Typography.mono(12)).foregroundStyle(Theme.muted).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
