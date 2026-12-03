import CrewdeckKit
import SwiftUI

/// Barrendero (`clean`, magenta): superficie de operación (3.7). La revisión tarda 8 a 10 minutos, así que
/// no se lanza sola. Todo lo que Mole limpia; no hay casillas por categoría (D-C3).
public struct BarrenderoScreen: View {
    private let model: BarrenderoModel

    public init(model: BarrenderoModel) {
        self.model = model
    }

    private let accent = Route.barrendero.accent

    public var body: some View {
        ActionFlowScreen(
            route: .barrendero, flow: model.flow,
            idleText: "Mole revisa cachés y restos sin borrar nada; después decides tú. Limpia todo lo que Mole propone: no se puede elegir por categorías, y lo que pide permisos de administrador se omite.",
            startLabel: "Revisar qué se puede limpiar",
            previewTitle: "Revisando qué se puede limpiar",
            previewEstimate: "Suele tardar 8 a 10 minutos.",
            applyTitle: "Limpiando tu Mac",
            applyEstimate: "Puede tardar varios minutos. No cierres Crewdeck hasta que termine.",
            applyLabel: "Limpiar…",
            preview: { preview },
            result: { result },
            onRefresh: { Task { await model.refresh() } })
    }

    @ViewBuilder private var preview: some View {
        if let report = model.flow.preview {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Bytes.format(model.previewTotal ?? 0))
                        .font(Typography.mono(40, semibold: true)).foregroundStyle(Theme.text)
                    Text("se pueden liberar").font(Typography.secondary).foregroundStyle(Theme.muted)
                    if let age = ConfirmSummary.age(of: model.flow.previewAt, now: Date()) {
                        Text(age).font(Typography.secondary).foregroundStyle(Theme.muted)
                    }
                }
                ActionList {
                    ForEach(report.items, id: \.id) { ActionItemRow(item: $0, isResult: false, accent: accent) }
                }
                if !model.flow.canApply {
                    Text("No hay nada que limpiar sin permisos de administrador. Crewdeck nunca usa sudo.")
                        .font(Typography.secondary).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    @ViewBuilder private var result: some View {
        if let report = model.flow.report {
            VStack(alignment: .leading, spacing: 14) {
                if let total = report.totalBytes {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Bytes.format(total)).font(Typography.mono(40, semibold: true)).foregroundStyle(Theme.text)
                        Text("según el informe de Mole").font(Typography.secondary).foregroundStyle(Theme.muted)
                    }
                }
                ActionList {
                    ForEach(report.items, id: \.id) { ActionItemRow(item: $0, isResult: true, accent: accent) }
                }
            }
        }
    }
}
