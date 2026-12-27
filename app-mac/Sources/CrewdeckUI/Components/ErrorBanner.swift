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
    let onDismiss: (() -> Void)?

    /// Alto máximo del texto: el banner no crece sin límite (el detalle entero va en «Copiar detalle» y en la ayuda).
    public static let messageLines = 2
    public static let hintLines = 2

    public init(_ presentacion: Presentacion, onRetry: (() -> Void)? = nil, onDismiss: (() -> Void)? = nil) {
        self.presentacion = presentacion
        self.onRetry = onRetry
        self.onDismiss = onDismiss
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
                    .lineLimit(Self.messageLines)
                    .fixedSize(horizontal: false, vertical: true)
                if let hint = presentacion.hint {
                    Text(hint)
                        .font(Typography.secondary)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(Self.hintLines)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(hint)
                }
            }
            Spacer(minLength: 12)
            if presentacion.canRetry, let onRetry {
                Button("Reintentar", action: onRetry).buttonStyle(CrewButtonStyle(accent: color))
            }
            if presentacion.canCopyDetail {
                Button("Copiar detalle") { copy() }.buttonStyle(CrewButtonStyle(accent: color))
            }
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cerrar aviso")
                .help("Cerrar aviso")
            }
        }
        .padding(10)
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
