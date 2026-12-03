import SwiftUI

/// Marcador de las pantallas que rellenan R11, R29 y R12. Cabecera con el nombre del ayudante.
public struct UnderConstruction: View {
    let title: String
    let summary: String?
    let accent: Color

    public init(title: String, summary: String? = nil, accent: Color) {
        self.title = title
        self.summary = summary
        self.accent = accent
    }

    public init(route: Route) {
        self.init(title: route.title, summary: route.summary, accent: route.accent)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Typography.screenTitle)
                .foregroundStyle(accent)
            if let summary {
                Text(summary)
                    .font(Typography.body)
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            Text("En construcción")
                .font(Typography.mono(13))
                .foregroundStyle(Theme.faint)
                .frame(maxWidth: .infinity)
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
