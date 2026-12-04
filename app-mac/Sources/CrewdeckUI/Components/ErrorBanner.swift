import AppKit
import CrewdeckKit
import SwiftUI

extension Presentacion.Severity {
    var color: Color {
        switch self {
        case .info: return Theme.info
        case .warning: return Theme.warning
        case .danger: return Theme.danger
        }
    }

    var symbol: String {
        switch self {
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .danger: return "xmark.octagon"
        }
    }
}

/// Banner de error o aviso (3.10). «Reintentar» y «Copiar detalle» según la presentación.
public struct ErrorBanner: View {
    let presentacion: Presentacion
    let onRetry: (() -> Void)?

    public init(_ presentacion: Presentacion, onRetry: (() -> Void)? = nil) {
        self.presentacion = presentacion
        self.onRetry = onRetry
    }

    public var body: some View {
        let color = presentacion.severity.color
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: presentacion.severity.symbol)
                .foregroundStyle(color)
                .font(.system(size: 16))
            VStack(alignment: .leading, spacing: 4) {
                Text(presentacion.message)
                    .font(Typography.body)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let hint = presentacion.hint {
                    Text(hint)
                        .font(Typography.mono(12))
                        .foregroundStyle(Theme.muted)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 12)
            if presentacion.canRetry, let onRetry {
                Button("Reintentar", action: onRetry).buttonStyle(CrewButtonStyle(accent: color))
            }
            if presentacion.canCopyDetail {
                Button("Copiar detalle") { copy() }.buttonStyle(CrewButtonStyle(accent: color))
            }
        }
        .padding(12)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(color.opacity(0.6), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private func copy() {
        let text = [presentacion.message, presentacion.hint].compactMap { $0 }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
