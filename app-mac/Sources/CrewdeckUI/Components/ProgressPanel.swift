import SwiftUI

/// Panel de progreso en la propia pantalla (3.10): barra indeterminada en el acento, tiempo
/// transcurrido (mm:ss), duración orientativa y «Cancelar» solo si la acción se puede cancelar.
public struct ProgressPanel: View {
    let title: String
    let elapsed: TimeInterval
    let estimate: String?
    let accent: Color
    let onCancel: (() -> Void)?

    public init(
        title: String, elapsed: TimeInterval, estimate: String? = nil, accent: Color = Theme.green,
        onCancel: (() -> Void)? = nil
    ) {
        self.title = title
        self.elapsed = elapsed
        self.estimate = estimate
        self.accent = accent
        self.onCancel = onCancel
    }

    public static func clock(_ elapsed: TimeInterval) -> String {
        let total = max(Int(elapsed), 0)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(Typography.ui(16, semibold: true))
                .foregroundStyle(Theme.text)
            IndeterminateBar(accent: accent)
            HStack {
                Text(Self.clock(elapsed))
                    .font(Typography.figure)
                    .foregroundStyle(accent)
                if let estimate {
                    Text(estimate)
                        .font(Typography.secondary)
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                if let onCancel {
                    Button("Cancelar", action: onCancel).buttonStyle(CrewButtonStyle(accent: accent))
                }
            }
        }
        .padding(16)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// `ProgressPanel` que cuenta el tiempo desde `start`.
public struct TickingProgressPanel: View {
    let title: String
    let start: Date
    let estimate: String?
    let accent: Color
    let onCancel: (() -> Void)?

    public init(
        title: String, start: Date, estimate: String? = nil, accent: Color = Theme.green,
        onCancel: (() -> Void)? = nil
    ) {
        self.title = title
        self.start = start
        self.estimate = estimate
        self.accent = accent
        self.onCancel = onCancel
    }

    public var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            ProgressPanel(
                title: title, elapsed: context.date.timeIntervalSince(start), estimate: estimate, accent: accent,
                onCancel: onCancel)
        }
    }
}

/// «Actualizando…» de una línea, cuando lo anterior sigue en pantalla.
struct UpdatingLine: View {
    var since: Date?
    var onCancel: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.muted)
            Text("Actualizando…").font(Typography.secondary).foregroundStyle(Theme.muted)
            if let since {
                Text(since, style: .timer).font(Typography.figure).foregroundStyle(Theme.muted)
            }
            if let onCancel {
                Button("Cancelar", action: onCancel).buttonStyle(CrewButtonStyle(accent: Theme.muted))
            }
        }
    }
}
