import CrewdeckKit
import SwiftUI

/// Pantalla completa «Falta Mole» (código 5): la orden exacta y el enlace a Diagnóstico.
public struct MissingMole: View {
    let command: String
    let onDiagnostico: (() -> Void)?

    public init(command: String = ErrorPresentation.missingMoleCommand, onDiagnostico: (() -> Void)? = nil) {
        self.command = command
        self.onDiagnostico = onDiagnostico
    }

    public var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "wrench.and.screwdriver")
                .font(.system(size: 36))
                .foregroundStyle(Theme.warning)
            Text("Falta Mole")
                .font(Typography.screenTitle)
                .foregroundStyle(Theme.text)
            Text("Los ayudantes necesitan Mole. Instálalo desde la Terminal con:")
                .font(Typography.body)
                .foregroundStyle(Theme.muted)
            Text(command)
                .font(Typography.mono(13))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Theme.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            if let onDiagnostico {
                Button("Abrir Diagnóstico", action: onDiagnostico).buttonStyle(CrewButtonStyle())
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
