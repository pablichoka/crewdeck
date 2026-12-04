import CrewdeckKit
import SwiftUI

/// Diagnóstico (transversal, gris): resumen de `doctor`, lista de comprobaciones con su detalle y pista,
/// y la versión de Mole, la anterior y el origen (3.7). Sin `core update` (D-C1).
public struct DiagnosticoScreen: View {
    @Bindable private var model: DiagnosticoModel

    public init(model: DiagnosticoModel) {
        self.model = model
    }

    public var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let error = model.doctorError {
                    ErrorBanner(error) { Task { await model.refresh() } }
                } else if let notice = model.exitNotice {
                    ErrorBanner(notice)
                }
                if let summary = model.report?.summary { summaryRow(summary) }
                if model.onboarding.needsAccessBanner { DiskAccessNotice(model: model.onboarding) }
                moleCard
                cacheCard
                if let checks = model.report?.checks { checksCard(checks) }
                if model.report == nil, model.doctorError == nil {
                    Text("Comprobando Crewdeck y Mole")
                        .font(Typography.body)
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 40)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .task { await model.refresh() }
        .sheet(isPresented: $model.showOnboarding) { OnboardingSheet(model: model.onboarding) }
    }

    // MARK: Cabecera y resumen

    private var header: some View {
        HStack(spacing: 14) {
            Monigote(id: "diagnostico", accent: Theme.muted, size: Monigote.headerSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(Route.diagnostico.title).font(Typography.screenTitle).foregroundStyle(Theme.text)
                Text(Route.diagnostico.summary).font(Typography.secondary).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button("Copiar informe") { model.copyReport() }
                .buttonStyle(CrewButtonStyle(accent: Theme.muted))
                .disabled(model.report == nil && model.core == nil)
            Button("Abrir guía de primer arranque") { model.showOnboarding = true }
                .buttonStyle(CrewButtonStyle(accent: Theme.muted))
            Button("Volver a comprobar") { Task { await model.refresh() } }
                .buttonStyle(CrewButtonStyle(accent: Theme.muted))
        }
    }

    private func summaryRow(_ summary: DoctorSummary) -> some View {
        let (headline, color): (String, Color) =
            switch model.health {
            case .error: ("Hay errores que corregir", Theme.danger)
            case .warning: ("Hay avisos que mirar", Theme.warning)
            default: ("Todo en orden", Theme.ok)
            }
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("RESUMEN").font(Typography.label).tracking(0.8).foregroundStyle(Theme.muted)
                Text(headline).font(Typography.ui(18, semibold: true)).foregroundStyle(color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            counter("Bien", summary.ok, Theme.ok)
            counter("Avisos", summary.warn, Theme.warning)
            counter("Errores", summary.error, Theme.danger)
            counter("Omitidas", summary.skipped, Theme.muted)
        }
        .padding(16)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.5), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func counter(_ name: String, _ value: Int, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)").font(Typography.mono(22, semibold: true)).foregroundStyle(color)
            Text(name).font(Typography.secondary).foregroundStyle(Theme.muted)
        }
        .frame(width: 78)
    }

    // MARK: Mole

    private var moleCard: some View {
        panel("MOLE") {
            VStack(alignment: .leading, spacing: 6) {
                if let error = model.coreError {
                    ErrorBanner(error)
                } else if model.core == nil {
                    Text("Sin datos").font(Typography.secondary).foregroundStyle(Theme.muted)
                }
                ForEach(Array(model.moleLines.enumerated()), id: \.offset) { _, line in
                    if model.coreError == nil {
                        Text(line).font(Typography.mono(12)).foregroundStyle(Theme.text).textSelection(.enabled)
                    }
                }
            }
        }
    }

    // MARK: Caché

    private var cacheCard: some View {
        panel("CACHÉ DE RESULTADOS") {
            VStack(alignment: .leading, spacing: 8) {
                Text(
                    "Crewdeck guarda el último resultado de cada pantalla en ~/Library/Caches/Crewdeck para enseñarlo al abrir sin volver a analizar. Se borra sola a los 30 días."
                )
                .font(Typography.secondary).foregroundStyle(Theme.muted)
                HStack(spacing: 12) {
                    Button("Borrar caché") { model.clearCache() }
                        .buttonStyle(CrewButtonStyle(accent: Theme.muted))
                    Text(model.cacheMessage ?? "Ocupa \(Bytes.format(model.cacheBytes))")
                        .font(Typography.secondary).foregroundStyle(Theme.muted)
                }
            }
        }
        .onAppear { model.refreshCacheSize() }
    }

    // MARK: Comprobaciones

    private func checksCard(_ checks: [Check]) -> some View {
        panel("COMPROBACIONES · \(checks.count)") {
            VStack(spacing: 0) {
                ForEach(Array(checks.enumerated()), id: \.offset) { index, check in
                    if index > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                    row(check)
                }
            }
        }
    }

    private func row(_ check: Check) -> some View {
        let color = Self.color(check.status)
        return HStack(alignment: .top, spacing: 12) {
            MedicoChip(text: DiagnosticoModel.statusText(check.status).uppercased(), color: color)
                .frame(width: 76, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(check.id).font(Typography.mono(12, semibold: true)).foregroundStyle(Theme.text)
                if let detail = check.detail {
                    Text(detail).font(Typography.secondary).foregroundStyle(Theme.muted).textSelection(.enabled)
                }
                if let hint = check.hint {
                    Text(hint).font(Typography.secondary).foregroundStyle(color).textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
    }

    static func color(_ status: CheckStatus) -> Color {
        switch status {
        case .ok: return Theme.ok
        case .warn: return Theme.warning
        case .error: return Theme.danger
        case .skipped: return Theme.muted
        }
    }

    private func panel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        MedicoCard(title: title) { content() }
    }
}
