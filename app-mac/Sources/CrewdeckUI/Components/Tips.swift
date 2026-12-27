import SwiftUI

/// Los globos se pintan en el `tipHost` de la ventana u hoja, no junto a cada vista: así ni se recortan, ni
/// los tapa lo que viene después, ni se comen el clic del botón (un `popover` sí lo hace al cerrarse).
private struct TipRequest {
    let text: String
    let anchor: Anchor<CGRect>
}

private struct TipKey: PreferenceKey {
    static var defaultValue: [TipRequest] { [] }
    static func reduce(value: inout [TipRequest], nextValue: () -> [TipRequest]) { value += nextValue() }
}

private struct HoverTip: ViewModifier {
    let text: String
    let forced: Bool
    @State private var hovering = false
    @State private var shown = false

    /// Lo justo para que no parpadee al cruzar la pantalla con el cursor (`.help` tarda más de un segundo).
    private static let delay = Duration.milliseconds(250)

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .task(id: hovering) {
                if hovering { try? await Task.sleep(for: Self.delay) }
                if !Task.isCancelled { shown = hovering }
            }
            .anchorPreference(key: TipKey.self, value: .bounds) { anchor in
                (shown || forced) && !text.isEmpty ? [TipRequest(text: text, anchor: anchor)] : []
            }
            .accessibilityHint(text)
    }
}

/// Coloca el globo centrado bajo `anchor`, sin salirse por los lados; encima si abajo no cabe.
struct TipLayout: Layout {
    let anchor: CGRect

    static let maxWidth: CGFloat = 300
    static let gap: CGFloat = 6
    static let margin: CGFloat = 8

    static func origin(anchor: CGRect, size: CGSize, in container: CGSize) -> CGPoint {
        let x = max(margin, min(anchor.midX - size.width / 2, container.width - size.width - margin))
        let below = anchor.maxY + gap
        let y = below + size.height <= container.height - margin ? below : max(margin, anchor.minY - gap - size.height)
        return CGPoint(x: x, y: y)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified)
            let width = min(ideal.width, Self.maxWidth, bounds.width - 2 * Self.margin)
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let origin = Self.origin(anchor: anchor, size: size, in: bounds.size)
            view.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(size))
        }
    }
}

private struct TipBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Typography.secondary)
            .foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.surface2)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.muted.opacity(0.5), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.6), radius: 8, y: 3)
    }
}

extension View {
    /// `forced` enseña el globo sin cursor (pruebas y capturas).
    func tip(_ text: String, forced: Bool = false) -> some View { modifier(HoverTip(text: text, forced: forced)) }

    /// Donde se pintan los globos; va en la raíz de la ventana y de cada hoja que use `tip`.
    func tipHost() -> some View {
        overlayPreferenceValue(TipKey.self) { tips in
            GeometryReader { proxy in
                if let tip = tips.last {
                    TipLayout(anchor: proxy[tip.anchor]) { TipBubble(text: tip.text) }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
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
        .tip(title)
        .accessibilityLabel(title)
    }
}
