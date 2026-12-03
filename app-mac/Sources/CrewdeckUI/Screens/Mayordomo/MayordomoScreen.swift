import CrewdeckKit
import SwiftUI

public struct MayordomoScreen: View {
    private let model: MayordomoModel

    public init(model: MayordomoModel) {
        self.model = model
    }

    private let accent = Theme.amber

    public var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Mayordomo").font(Typography.screenTitle).foregroundStyle(accent).neonGlow(accent)
                Spacer()
                if let total = model.total {
                    Text("Total \(Bytes.format(total))").font(Typography.mono(16, semibold: true)).foregroundStyle(Theme.text)
                }
            }
            if let error = model.error { ErrorBanner(error, onRetry: { Task { await model.refresh() } }) }
            if let notice = model.notice { ErrorBanner(notice) }
            MayordomoTerminalBar(action: model.terminal, accent: accent)
            if model.phase == .loading && model.report == nil {
                TickingProgressPanel(title: "Leyendo las apps instaladas", start: Date(), accent: accent)
            }
            if model.report != nil {
                controls($model.query)
                list
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .task { await model.loadIfNeeded() }
    }

    private func controls(_ query: Binding<String>) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                if model.staticRender {
                    Text(query.wrappedValue.isEmpty ? "Buscar por nombre" : query.wrappedValue)
                        .font(Typography.body).foregroundStyle(Theme.muted)
                    Spacer()
                } else {
                    TextField("Buscar por nombre", text: query).textFieldStyle(.plain).font(Typography.body)
                        .foregroundStyle(Theme.text)
                }
            }
            .padding(.horizontal, 10).frame(height: 28).frame(maxWidth: 320)
            .background(Theme.surface2)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            HStack(spacing: 0) {
                sortButton("Tamaño", .size)
                sortButton("Nombre", .name)
            }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            Spacer()
            Text("\(model.visible.count) de \(model.report?.items.count ?? 0)").font(Typography.secondary).foregroundStyle(Theme.muted)
        }
    }

    private func sortButton(_ title: String, _ sort: MayordomoModel.Sort) -> some View {
        let active = model.sort == sort
        return Button(title) { model.sort = sort }
            .buttonStyle(.plain)
            .font(Typography.ui(13, semibold: true))
            .foregroundStyle(active ? Color.black : Theme.text)
            .padding(.horizontal, 14).frame(height: 28)
            .background(active ? accent : Theme.surface)
    }

    private var list: some View {
        let stack = LazyVStack(spacing: 0) {
            ForEach(model.staticRender ? Array(model.visible.prefix(16)) : model.visible, id: \.id) { item in
                row(item).zIndex(item.id == model.forcedHoverID ? 1 : 0)
            }
        }
        return Group {
            if model.staticRender {
                VStack(spacing: 0) { stack; Spacer(minLength: 0) }
            } else {
                ScrollView { stack }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
        .overlay {
            if model.visible.isEmpty {
                Text(model.query.isEmpty ? "No hay apps en la lista." : "Ninguna app se llama así.")
                    .font(Typography.body).foregroundStyle(Theme.muted)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func row(_ item: SoftwareItem) -> some View {
        HStack(spacing: 10) {
            Text(item.name).font(Typography.body).foregroundStyle(Theme.text).lineLimit(1)
            if let tag = TypeTag.source(item.source, sizeBytes: item.sizeBytes, accent: accent, forceHover: item.id == model.forcedHoverID) {
                tag
            }
            Spacer(minLength: 8)
            if let used = MayordomoModel.lastUsedText(item.lastUsed) {
                Text(used).font(Typography.secondary).foregroundStyle(Theme.muted)
            }
            if let size = item.sizeBytes {
                Text(Bytes.format(size)).font(Typography.figure).foregroundStyle(Theme.text).frame(minWidth: 80, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
    }
}
