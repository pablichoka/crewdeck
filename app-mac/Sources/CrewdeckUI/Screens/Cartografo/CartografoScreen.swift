import AppKit
import CrewdeckKit
import SwiftUI

public struct CartografoScreen: View {
    private let model: CartografoModel

    public init(model: CartografoModel) {
        self.model = model
    }

    private let accent = Theme.cyan

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let error = model.error {
                ErrorBanner(error, onRetry: { Task { await model.retry() } })
            }
            if let notice = model.trash.notice { ErrorBanner(notice) }
            switch model.phase {
            case .loading(let path, let since):
                TickingProgressPanel(
                    title: "Analizando \(path)", start: since, estimate: "Una carpeta grande puede tardar unos minutos.",
                    accent: accent, onCancel: { Task { await model.cancel() } })
            default:
                if let analysis = model.current { content(analysis) } else if model.error == nil { start }
            }
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .sheet(isPresented: Binding(get: { model.trash.pending != nil }, set: { if !$0 { model.trash.dismiss() } })) {
            CartografoTrashSheet(model: model)
        }
    }

    // MARK: Cabecera

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Monigote(id: "cartografo", accent: accent, size: Monigote.headerSize)
                Text("Cartógrafo").font(Typography.screenTitle).foregroundStyle(accent).neonGlow(accent)
                Spacer()
                Button("↑ Subir") { Task { await model.goUp() } }
                    .buttonStyle(CrewButtonStyle(accent: accent))
                    .disabled(model.parentPath == nil || model.isLoading)
                Button("Elegir carpeta…") { choose() }
                    .buttonStyle(CrewButtonStyle(accent: accent)).disabled(model.isLoading)
                Button("Volver a analizar ⌘R") { Task { await model.refresh() } }
                    .buttonStyle(CrewButtonStyle(accent: accent)).disabled(model.currentPath == nil || model.isLoading)
            }
            if !model.breadcrumbs.isEmpty {
                HStack(spacing: 6) {
                    let crumbs = model.breadcrumbs
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { index, crumb in
                        if index > 0 { Text("/").foregroundStyle(Theme.faint) }
                        Button(crumb.title) { Task { await model.open(crumb.path) } }
                            .buttonStyle(.plain)
                            .foregroundStyle(index == crumbs.count - 1 ? Theme.text : Theme.muted)
                            .disabled(model.isLoading)
                    }
                }
                .font(Typography.mono(13))
            }
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Route.cartografo.summary).font(Typography.body).foregroundStyle(Theme.muted)
            Text("Elige una carpeta para ver qué ocupa más. El primer análisis no se lanza solo.")
                .font(Typography.secondary).foregroundStyle(Theme.muted)
            Button("Analizar mi carpeta personal") { Task { await model.analyzeHome() } }
                .buttonStyle(CrewButtonStyle(accent: accent))
        }
        .padding(.top, 8)
    }

    // MARK: Contenido

    @ViewBuilder
    private func content(_ analysis: CartografoModel.Analysis) -> some View {
        let data = analysis.data
        summary(analysis)
        if let notice = model.scanNotice { ErrorBanner(notice) }
        TreemapView(
            items: data.entries.map {
                TreemapItem(id: $0.path, name: $0.name, sizeBytes: $0.sizeBytes, isDir: $0.isDir, category: $0.kind.category)
            },
            selected: model.selection,
            onSelect: { model.toggle($0.id) },
            onOpen: { item in if item.isDir { Task { await model.open(item.id) } } })
        tabs(data)
        list(data)
        selectionBar
    }

    private func summary(_ analysis: CartografoModel.Analysis) -> some View {
        let data = analysis.data
        return HStack(spacing: 18) {
            Text(Bytes.format(data.totalBytes)).font(Typography.mono(20, semibold: true)).foregroundStyle(Theme.text)
            if let files = data.totalFiles {
                Text("\(files) ficheros").font(Typography.secondary).foregroundStyle(Theme.muted)
            }
            statusChip(data.scanStatus)
            Text(Self.ago(analysis.at)).font(Typography.secondary).foregroundStyle(Theme.muted)
        }
    }

    private func statusChip(_ status: ScanStatus) -> some View {
        let (text, color): (String, Color) = switch status {
        case .complete: ("Completo", Theme.ok)
        case .partial: ("Parcial", Theme.warning)
        case .unavailable: ("No disponible", Theme.danger)
        }
        return Text(text).font(Typography.label).foregroundStyle(color)
    }

    private static func ago(_ date: Date) -> String {
        if abs(date.timeIntervalSinceNow) < 60 { return "analizado hace un momento" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.unitsStyle = .full
        return "analizado " + formatter.localizedString(for: date, relativeTo: Date())
    }

    private func tabs(_ data: Analyze) -> some View {
        HStack(spacing: 0) {
            tabButton("Contenido (\(data.entries.count))", .entries)
            tabButton("Ficheros grandes (\(data.largeFiles?.count ?? 0))", .large)
        }
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .fixedSize()
    }

    private func tabButton(_ title: String, _ tab: CartografoModel.Tab) -> some View {
        let active = model.tab == tab
        return Button(title) { model.tab = tab }
            .buttonStyle(.plain)
            .font(Typography.ui(13, semibold: true))
            .foregroundStyle(active ? Color.black : Theme.text)
            .padding(.horizontal, 14).frame(height: 28)
            .background(active ? accent : Theme.surface)
    }

    private struct Row: Identifiable {
        let path: String, name: String, size: Int, isDir: Bool, kind: Kind
        var id: String { path }
    }

    private func rows(_ data: Analyze) -> [Row] {
        switch model.tab {
        case .entries: return data.entries.map { Row(path: $0.path, name: $0.name, size: $0.sizeBytes, isDir: $0.isDir, kind: $0.kind) }
        case .large: return (data.largeFiles ?? []).map { Row(path: $0.path, name: $0.name, size: $0.sizeBytes, isDir: false, kind: $0.kind) }
        }
    }

    private func list(_ data: Analyze) -> some View {
        let rows = rows(data)
        let maxSize = max(rows.map(\.size).max() ?? 1, 1)
        let stack = LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                rowView(row, maxSize: maxSize)
                    .zIndex(row.path == model.forcedHoverPath ? 1 : 0)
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
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func rowView(_ row: Row, maxSize: Int) -> some View {
        let selected = model.selection.contains(row.path)
        let moved = model.trash.moved.contains(row.path)
        return HStack(spacing: 10) {
            Button { model.toggle(row.path) } label: {
                Image(systemName: selected ? "checkmark.square.fill" : "square").foregroundStyle(selected ? accent : Theme.muted)
            }
            .buttonStyle(.plain)
            .disabled(moved)
            .accessibilityLabel("Seleccionar \(row.name)")
            Image(systemName: row.isDir ? "folder" : "doc").foregroundStyle(row.isDir ? accent : Theme.muted).frame(width: 18)
            Text(row.name).font(Typography.body).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                .strikethrough(moved)
            if moved {
                Text("Movida a la Papelera").font(Typography.secondary).foregroundStyle(Theme.muted)
            } else if let tag = TypeTag.file(row.kind, sizeBytes: row.size, accent: accent, forceHover: row.path == model.forcedHoverPath) {
                tag
            }
            Spacer(minLength: 8)
            Text(Bytes.format(row.size)).font(Typography.figure).foregroundStyle(Theme.text)
            GeometryReader { proxy in
                Capsule().fill(accent.opacity(0.7))
                    .frame(width: max(2, proxy.size.width * CGFloat(row.size) / CGFloat(maxSize)), height: 4)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(width: 110, height: 28)
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(selected ? Theme.surface2 : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if row.isDir { Task { await model.open(row.path) } } }
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            if model.selection.isEmpty {
                Text("Marca carpetas o ficheros para verlos en Finder. Doble clic en una carpeta para entrar.")
                    .font(Typography.secondary).foregroundStyle(Theme.muted)
            } else {
                Text("\(model.selectedItems.count) \(model.selectedItems.count == 1 ? "seleccionado" : "seleccionados") · \(Bytes.format(model.selectedBytes))")
                    .font(Typography.figure).foregroundStyle(Theme.text)
                Button("Mostrar en Finder") { model.revealSelection() }.buttonStyle(CrewButtonStyle(accent: accent))
                Button("Mover a la Papelera…") { model.requestTrash() }
                    .buttonStyle(CrewButtonStyle(accent: Theme.danger, destructive: true))
            }
            if !model.trash.moved.isEmpty {
                Button("Volver a analizar") { model.trash.clearMoved(); Task { await model.refresh() } }
                    .buttonStyle(CrewButtonStyle(accent: accent)).disabled(model.isLoading)
            }
            Spacer()
        }
        .frame(minHeight: 28)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Analizar"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.open(url.path) }
    }
}
