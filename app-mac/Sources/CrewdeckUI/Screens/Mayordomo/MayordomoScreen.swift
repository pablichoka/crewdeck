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
            HStack(spacing: 14) {
                Monigote(id: "mayordomo", accent: accent, size: Monigote.headerSize)
                Text("Mayordomo").font(Typography.screenTitle).foregroundStyle(accent).neonGlow(accent)
                Spacer()
                if let total = model.total {
                    Text("Total \(Bytes.format(total))").font(Typography.mono(16, semibold: true)).foregroundStyle(Theme.text)
                }
                IconButton(title: "Actualizar (⌘R)", symbol: "arrow.clockwise", accent: accent) { Task { await model.refresh() } }
                    .disabled(model.phase == .loading)
            }
            if model.phase == .loading && model.report != nil {
                UpdatingLine()
            } else if let at = model.loadedAt {
                FreshnessLine(verb: "Leído", date: at, stale: model.isStale)
            }
            if let error = model.error { ErrorBanner(error, onRetry: { Task { await model.refresh() } }) }
            if let notice = model.notice { ErrorBanner(notice) }
            if model.phase == .loading && model.report == nil {
                TickingProgressPanel(title: "Leyendo las apps instaladas", start: model.loadingStartedAt ?? Date(), accent: accent)
            }
            if model.report != nil {
                controls($model.query)
                if let selected = model.selectedItem { detail(selected) }
                list
            }
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .task { await model.autoload() }
        .sheet(isPresented: Binding(get: { model.uninstall.isOpen }, set: { if !$0 { model.uninstall.dismiss() } })) {
            UninstallSheet(flow: model.uninstall)
        }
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
            .padding(.horizontal, 10).frame(height: 32).frame(maxWidth: 320)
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
            .padding(.horizontal, 14).frame(height: 32)
            .background(active ? accent : Theme.surface)
    }

    /// Anchos de las columnas: la etiqueta, «Último uso» y el tamaño alinean fila a fila aunque falte un dato.
    enum Column {
        static let tag: CGFloat = 108
        static let lastUsed: CGFloat = 200
        static let size: CGFloat = 100
        static let action: CGFloat = 140
    }

    /// Botón «Desinstalar…» (o el motivo por el que no hay) de una fila o del panel de detalle.
    @ViewBuilder private func uninstallControl(_ item: SoftwareItem, compact: Bool) -> some View {
        switch model.availability(of: item) {
        case .checking:
            Color.clear
        case .available:
            Button("Desinstalar…") { Task { await model.startUninstall(item) } }
                .buttonStyle(CrewButtonStyle(accent: accent))
                .disabled(model.uninstall.isOpen)
        case .protected(let reason):
            Text(compact ? "Protegida" : reason).font(Typography.secondary).foregroundStyle(Theme.muted)
                .lineLimit(compact ? 1 : 2).tip(reason)
        case .notFound:
            Text(compact ? "Sin .app" : MayordomoModel.notFoundText).font(Typography.secondary)
                .foregroundStyle(Theme.muted).lineLimit(compact ? 1 : 2).tip(MayordomoModel.notFoundText)
        }
    }

    /// Panel de la fila seleccionada: nombre, versión, ruta, tamaño y «Desinstalar…».
    private func detail(_ row: MayordomoModel.Row) -> some View {
        let item = row.item
        var facts: [String] = [item.source]
        if let version = model.apps[item.id]?.version { facts.append("versión \(version)") }
        facts.append(MayordomoModel.sizeText(item.sizeBytes))
        if let used = MayordomoModel.lastUsedText(item.lastUsed) { facts.append(used) }
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(Typography.ui(16, semibold: true)).foregroundStyle(Theme.text).lineLimit(1)
                    .truncationMode(.middle)
                Text(facts.joined(separator: " · ")).font(Typography.secondary).foregroundStyle(Theme.muted).lineLimit(1)
                Text(model.apps[item.id]?.path ?? "Sin ruta conocida").font(Typography.mono(11))
                    .foregroundStyle(Theme.faint).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            uninstallControl(item, compact: false).frame(maxWidth: 360, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(accent.opacity(0.7), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var list: some View {
        let rows = model.staticRender ? Array(model.rows.prefix(16)) : model.rows
        let stack = LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                self.row(row, isFirst: row.key == model.rows.first?.key)
                    .zIndex(row.item.id == model.forcedHoverID ? 1 : 0)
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

    private func row(_ row: MayordomoModel.Row, isFirst: Bool) -> some View {
        let item = row.item
        return HStack(spacing: 10) {
            Group {
                if let tag = TypeTag.source(
                    item.source, sizeBytes: item.sizeBytes, accent: accent,
                    forceHover: item.id == model.forcedHoverID, bubbleBelow: isFirst)
                {
                    tag
                }
            }
            .frame(width: Column.tag, alignment: .leading)
            Text(item.name).font(Typography.body).foregroundStyle(Theme.text).lineLimit(1)
                .truncationMode(.tail)
                .help(item.name)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.hasLastUsed {
                Text(MayordomoModel.lastUsedText(item.lastUsed) ?? "")
                    .font(Typography.secondary).foregroundStyle(Theme.muted).lineLimit(1)
                    .frame(width: Column.lastUsed, alignment: .trailing)
            }
            Text(MayordomoModel.sizeText(item.sizeBytes))
                .font(Typography.figure).foregroundStyle(item.sizeBytes == nil ? Theme.muted : Theme.text)
                .lineLimit(1)
                .frame(width: Column.size, alignment: .trailing)
            uninstallControl(item, compact: true)
                .frame(width: Column.action, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(row.key == model.selectedKey ? accent.opacity(0.12) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { model.selectedKey = row.key }
    }
}
