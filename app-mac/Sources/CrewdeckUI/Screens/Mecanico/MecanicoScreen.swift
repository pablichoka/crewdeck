import CrewdeckKit
import SwiftUI

/// Mecánico (`optimize`, violeta): vista previa agrupada por resultado previsto, hoja y resultado por tarea (3.7).
public struct MecanicoScreen: View {
    private let model: MecanicoModel

    public init(model: MecanicoModel) {
        self.model = model
    }

    private let accent = Route.mecanico.accent

    public var body: some View {
        ActionFlowScreen(
            route: .mecanico, flow: model.flow,
            idleText: "Mole revisa qué ajustes de mantenimiento harían algo y te los muestra agrupados. Aplicas todos los que tocan, no se pueden elegir de uno en uno.",
            startLabel: "Revisar tareas",
            previewTitle: "Revisando las tareas de mantenimiento",
            previewEstimate: "Puede tardar varios minutos.",
            applyTitle: "Aplicando las tareas",
            applyEstimate: "Puede tardar varios minutos. No cierres Crewdeck hasta que termine.",
            applyLabel: "Aplicar…",
            preview: { preview },
            result: { result },
            onRefresh: { Task { await model.refresh() } })
    }

    @ViewBuilder private var preview: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let age = ConfirmSummary.age(of: model.flow.previewAt, now: Date()) {
                Text(age).font(Typography.secondary).foregroundStyle(Theme.muted)
            }
            ForEach(model.groups, id: \.kind) { group in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(group.kind.title).font(Typography.ui(14, semibold: true)).foregroundStyle(color(group.kind))
                        Text("\(group.items.count)").font(Typography.label).foregroundStyle(Theme.muted)
                    }
                    ActionList {
                        ForEach(group.items, id: \.id) { ActionItemRow(item: $0, isResult: false, accent: color(group.kind), showDetail: false) }
                    }
                }
            }
            if !model.flow.canApply {
                Text("Ninguna tarea cambiaría nada ahora mismo.").font(Typography.secondary).foregroundStyle(Theme.muted)
            }
        }
    }

    /// «Requiere atención» en aviso (3.7); el resto, en el acento de la sección.
    private func color(_ kind: OptimizeGroupKind) -> Color {
        switch kind {
        case .attention: return Theme.warning
        case .unchanged, .skipped, .unavailable, .other: return Theme.muted
        case .needsPrivileges: return Theme.warning
        case .willApply: return accent
        }
    }

    @ViewBuilder private var result: some View {
        if let report = model.flow.report {
            VStack(alignment: .leading, spacing: 14) {
                let failed = report.items.filter { $0.status == .failed }.count
                let done = report.items.filter { $0.status == .done }.count
                let skipped = report.items.count - done - failed
                Text("\(done == 1 ? "1 hecha" : "\(done) hechas") · \(failed == 1 ? "1 con error" : "\(failed) con error") · \(skipped == 1 ? "1 omitida" : "\(skipped) omitidas")")
                    .font(Typography.mono(14, semibold: true)).foregroundStyle(Theme.text)
                ActionList {
                    ForEach(report.items, id: \.id) { ActionItemRow(item: $0, isResult: true, accent: accent) }
                }
            }
        }
    }
}
