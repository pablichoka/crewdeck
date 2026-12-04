import CrewdeckKit
import SwiftUI

/// Aviso del Acceso Completo al Disco: lo muestran Inicio y Cartógrafo mientras la sonda diga que no hay
/// acceso. Según el caso pide el permiso o explica cómo repararlo; con la sonda en «concedido» no existe.
public struct DiskAccessNotice: View {
    let model: OnboardingModel

    public init(model: OnboardingModel) {
        self.model = model
    }

    public var body: some View {
        if let title = DiskAccessText.title(model.advice) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(Typography.ui(14, semibold: true)).foregroundStyle(Theme.text)
                        if let steps = DiskAccessText.steps(model.advice) {
                            Text(steps).font(Typography.secondary).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 12)
                }
                HStack(spacing: 10) {
                    Button("Abrir Ajustes") { model.openSettings() }
                        .buttonStyle(CrewButtonStyle(accent: Theme.warning))
                    if model.advice == .ask {
                        Button("Ya lo he dado") { model.claimGranted() }
                            .buttonStyle(CrewButtonStyle(accent: Theme.muted))
                    }
                    Button("Comprobar de nuevo") {
                        model.checkAccess()
                        Task { await model.checkHelperAccess() }
                    }
                    .buttonStyle(CrewButtonStyle(accent: Theme.muted))
                }
                .padding(.leading, 28)
            }
            .padding(12)
            .background(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.warning.opacity(0.6), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .contain)
        }
    }
}
