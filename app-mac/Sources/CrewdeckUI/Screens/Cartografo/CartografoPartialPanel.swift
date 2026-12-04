import CrewdeckKit
import SwiftUI

/// Aviso de un análisis incompleto: explica el motivo, lista (plegable) qué carpetas faltan y ofrece
/// «Reintentar solo lo que falló», que reanaliza únicamente esas carpetas.
struct CartografoPartialPanel: View {
    let model: CartografoModel
    let accent: Color

    var body: some View {
        if let partial = model.partial {
            VStack(alignment: .leading, spacing: 10) {
                ErrorBanner(Presentacion(style: .banner, severity: partial.severity, message: partial.message))
                if partial.kind == .needsAccess, let onboarding = model.onboarding {
                    DiskAccessNotice(model: onboarding)
                }
                if !partial.folders.isEmpty {
                    PartialFolderList(folders: partial.folders, alwaysOpen: model.staticRender)
                }
                PartialActions(model: model, partial: partial, accent: accent)
            }
        }
    }

    static func reason(_ reason: UnreadReason) -> String {
        switch reason {
        case .permission: return "protegida por macOS"
        case .missing: return "ya no existe"
        case .otherUser: return "de otro usuario"
        case .error: return "error al leerla"
        }
    }

    /// `~` en lugar de la carpeta personal.
    static func display(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

/// Lista plegable de las carpetas que faltan (con el motivo de cada una).
struct PartialFolderList: View {
    let folders: [Unread]
    let alwaysOpen: Bool
    @State private var expanded = false

    private static let shown = 50

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded || alwaysOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                    Text("Carpetas que faltan (\(folders.count))").font(Typography.ui(13, semibold: true))
                }
                .foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            if expanded || alwaysOpen {
                rows.padding(.leading, 16)
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(folders.prefix(Self.shown)), id: \.path) { item in
                PartialFolderRow(item: item)
            }
            if folders.count > Self.shown {
                Text("y \(folders.count - Self.shown) más").font(Typography.secondary).foregroundStyle(Theme.muted)
            }
        }
    }
}

struct PartialFolderRow: View {
    let item: Unread

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(CartografoPartialPanel.display(item.path)).font(Typography.mono(12)).foregroundStyle(Theme.text)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(CartografoPartialPanel.reason(item.reason)).font(Typography.secondary).foregroundStyle(Theme.muted)
        }
    }
}

/// «Reintentar solo lo que falló» y su progreso.
struct PartialActions: View {
    let model: CartografoModel
    let partial: CartografoModel.Partial
    let accent: Color

    var body: some View {
        HStack(spacing: 12) {
            if partial.canRetry {
                Button("Reintentar solo lo que falló") { Task { await model.retryUnread() } }
                    .buttonStyle(CrewButtonStyle(accent: accent))
                    .disabled(model.retryProgress != nil || model.isLoading)
            }
            Text(caption).font(Typography.secondary).foregroundStyle(Theme.muted)
        }
    }

    private var caption: String {
        if let progress = model.retryProgress { return "Leyendo \(progress.done) de \(progress.total) carpetas" }
        return partial.kind == .needsAccess ? "Cuando lo hayas dado, solo se vuelven a leer esas carpetas." : ""
    }
}
