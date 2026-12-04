import CrewdeckKit
import SwiftUI

/// «analizado hace 26 minutos» y, pasada la caducidad, «puede estar desactualizado» (no se reescanea solo).
struct FreshnessLine: View {
    let verb: String
    let date: Date
    let stale: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text("\(verb) \(Ago.text(from: date))").foregroundStyle(Theme.muted)
            if stale {
                Text("· puede estar desactualizado").foregroundStyle(Theme.warning)
            }
        }
        .font(Typography.secondary)
        .accessibilityElement(children: .combine)
    }
}
