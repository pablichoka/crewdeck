import SwiftUI

/// Muestra `text` en un globo al pasar el cursor, sin la espera de `.help`.
private struct HoverTip: ViewModifier {
    let text: String
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onHover { shown = $0 }
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                Text(text)
                    .font(Typography.secondary)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280, alignment: .leading)
                    .padding(12)
            }
            .accessibilityHint(text)
    }
}

extension View {
    func tip(_ text: String) -> some View { modifier(HoverTip(text: text)) }
}

/// «i» que guarda la explicación fuera de la vista.
struct InfoTip: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 15))
            .foregroundStyle(Theme.muted)
            .tip(text)
            .accessibilityLabel(text)
    }
}

/// Dato corto: icono y valor; el nombre completo, en el globo.
struct Fact: View {
    let symbol: String
    let value: String
    let tip: String
    var color = Theme.muted

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 13))
            Text(value).font(Typography.mono(12)).lineLimit(1)
        }
        .foregroundStyle(color)
        .tip(tip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tip): \(value)")
    }
}

/// Botón de solo icono, con el nombre de la acción al pasar el cursor.
struct IconButton: View {
    let title: String
    let symbol: String
    var accent = Theme.green
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 18)
        }
        .buttonStyle(CrewButtonStyle(accent: accent))
        .help(title)
        .accessibilityLabel(title)
    }
}
