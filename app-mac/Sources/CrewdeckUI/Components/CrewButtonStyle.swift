import SwiftUI

/// Botón de la interfaz: borde y texto en el acento; el destructivo es peligro con texto negro (3.1).
/// Dibujado en SwiftUI puro para que también salga en las capturas (`ImageRenderer`).
public struct CrewButtonStyle: ButtonStyle {
    let accent: Color
    let destructive: Bool

    public init(accent: Color = Theme.green, destructive: Bool = false) {
        self.accent = accent
        self.destructive = destructive
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.ui(13, semibold: true))
            .foregroundStyle(destructive ? Color.black : Theme.text)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(destructive ? Theme.danger : (configuration.isPressed ? Theme.border : Theme.surface2))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(destructive ? Theme.danger : accent, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Barra indeterminada en el acento (SwiftUI puro; `ProgressView` es de AppKit y no sale en las capturas).
public struct IndeterminateBar: View {
    let accent: Color

    public init(accent: Color) {
        self.accent = accent
    }

    public var body: some View {
        TimelineView(.animation) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
            GeometryReader { proxy in
                let segment = proxy.size.width * 0.3
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surface2)
                    Capsule().fill(accent)
                        .frame(width: segment)
                        .offset(x: (proxy.size.width - segment) * phase)
                }
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
        .accessibilityLabel("En curso")
    }
}
