import AppKit
import CrewdeckKit
import SwiftUI

/// Lo que la hoja hace fuera de la app (Finder, Ajustes, Papelera, portapapeles). Las pruebas y las capturas no
/// abren nada.
@MainActor public struct UninstallSheetActions {
    public var reveal: (String) -> Void
    public var openTrash: () -> Void
    public var openSettings: () -> Void
    public var copy: (String) -> Void

    public init(
        reveal: @escaping (String) -> Void, openTrash: @escaping () -> Void, openSettings: @escaping () -> Void,
        copy: @escaping (String) -> Void
    ) {
        self.reveal = reveal
        self.openTrash = openTrash
        self.openSettings = openSettings
        self.copy = copy
    }

    public static let live = UninstallSheetActions(
        reveal: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: $0)]) },
        openTrash: { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) },
        openSettings: { NSWorkspace.shared.open(DiskAccessText.settingsURL) },
        copy: {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString($0, forType: .string)
        })

    public static let none = UninstallSheetActions(reveal: { _ in }, openTrash: {}, openSettings: {}, copy: { _ in })
}

/// Hoja de «Desinstalar…» del Mayordomo, con el estilo de la de confirmación del Barrendero: restos agrupados
/// por confianza con casillas, aviso de la Papelera, texto `DESINSTALAR` y «Cancelar» como botón por defecto.
public struct UninstallSheet: View {
    public static let width: CGFloat = 640
    /// Alto máximo de la lista de restos; pasado eso se desplaza.
    public static let maxListHeight: CGFloat = 230
    static let rowHeight: CGFloat = 30
    static let headerHeight: CGFloat = 26

    let flow: UninstallFlow
    let actions: UninstallSheetActions
    /// Solo capturas: `ImageRenderer` no dibuja `ScrollView` ni `TextField`.
    let staticRender: Bool
    private let accent = Theme.amber

    public init(flow: UninstallFlow, actions: UninstallSheetActions = .live, staticRender: Bool = false) {
        self.flow = flow
        self.actions = actions
        self.staticRender = staticRender
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            switch flow.phase {
            case .idle: EmptyView()
            case .loading: loading
            case .review: review
            case .applying: applying
            case .result: result
            }
        }
        .padding(24)
        .frame(width: Self.width)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .interactiveDismissDisabled(flow.phase == .applying || flow.isUndoing)
    }

    // MARK: Cabecera

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Typography.ui(20, semibold: true)).foregroundStyle(Theme.text)
                .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
            if let target = flow.target {
                Text(subtitle(target)).font(Typography.secondary).foregroundStyle(Theme.muted).lineLimit(1)
                Text(target.app.path).font(Typography.mono(11)).foregroundStyle(Theme.faint)
                    .lineLimit(1).truncationMode(.middle).help(target.app.path)
            }
        }
    }

    private var title: String {
        let name = flow.target?.name ?? "la app"
        switch flow.phase {
        case .result: return flow.outcome?.cancelled == true ? "Desinstalación cancelada" : "Resultado de desinstalar «\(name)»"
        case .applying: return "Desinstalando «\(name)»…"
        default: return "¿Desinstalar «\(name)»?"
        }
    }

    private func subtitle(_ target: UninstallTarget) -> String {
        var parts: [String] = []
        if let version = target.app.version { parts.append("Versión \(version)") }
        if let size = flow.leftovers?.app.sizeBytes { parts.append("la app ocupa \(Bytes.format(size))") }
        if target.source == "Homebrew" { parts.append("instalada con Homebrew") }
        return parts.isEmpty ? " " : parts.joined(separator: " · ")
    }

    // MARK: Leyendo restos

    private var loading: some View {
        VStack(alignment: .leading, spacing: 12) {
            TickingProgressPanel(
                title: "Buscando los restos de «\(flow.target?.name ?? "la app")»", start: flow.since ?? Date(), accent: accent,
                onCancel: { Task { await flow.cancelLoading() } })
        }
    }

    // MARK: Revisión

    @ViewBuilder private var review: some View {
        if let error = flow.error { ErrorBanner(error) }
        if flow.needsDiskAccess {
            permission
        } else if let leftovers = flow.leftovers {
            if flow.appIsRunning { runningNotice }
            if let cask = flow.homebrewCask { brewNote(cask) }
            list
            summaryLine(leftovers)
            if !leftovers.excluded.isEmpty { excludedNote(leftovers.excluded) }
            trashNote
            confirmRow
        } else {
            HStack {
                Spacer()
                Button("Comprobar de nuevo") { Task { await flow.recheck() } }
                    .buttonStyle(CrewButtonStyle(accent: accent))
                Button("Cerrar") { flow.dismiss() }.buttonStyle(CrewButtonStyle(accent: accent))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(DiskAccessText.title(flow.diskAdvice) ?? "Falta el Acceso total al disco")
                .font(Typography.ui(15, semibold: true)).foregroundStyle(Theme.warning)
            Text(
                "Para mover una app y sus restos a la Papelera, macOS exige que Crewdeck tenga Acceso total al disco. "
                    + (flow.diskAdvice == .ask
                        ? "Ajustes del Sistema → Privacidad y seguridad → Acceso total al disco: activa Crewdeck y vuelve a pulsar «Comprobar de nuevo»."
                        : (DiskAccessText.steps(flow.diskAdvice) ?? "")))
                .font(Typography.secondary).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Text("Mientras no lo tenga, Crewdeck no intenta desinstalar nada.")
                .font(Typography.secondary).foregroundStyle(Theme.muted)
            HStack(spacing: 12) {
                Spacer()
                Button("Abrir Ajustes") { actions.openSettings() }.buttonStyle(CrewButtonStyle(accent: accent))
                Button("Comprobar de nuevo") { Task { await flow.recheck() } }
                    .buttonStyle(CrewButtonStyle(accent: accent))
                Button("Cerrar") { flow.dismiss() }.buttonStyle(CrewButtonStyle(accent: accent))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.warning.opacity(0.6), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var runningNotice: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("La app está abierta").font(Typography.ui(13, semibold: true)).foregroundStyle(Theme.warning)
                Text("Ciérrala tú (⌘Q) y pulsa «Comprobar de nuevo». Crewdeck no cierra tus apps; hasta entonces no se puede desinstalar.")
                    .font(Typography.secondary).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Comprobar de nuevo") { Task { await flow.recheck() } }.buttonStyle(CrewButtonStyle(accent: accent))
        }
        .padding(10)
        .background(Theme.background)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.warning.opacity(0.6), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func brewNote(_ cask: HomebrewCask) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Instalada con Homebrew").font(Typography.ui(13, semibold: true)).foregroundStyle(Theme.info)
            Text("Crewdeck no ejecuta Homebrew. Si quieres que Homebrew también la olvide, hazlo tú después con:")
                .font(Typography.secondary).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(cask.uninstallCommand).font(Typography.mono(12)).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer(minLength: 8)
                Button("Copiar") { actions.copy(cask.uninstallCommand) }.buttonStyle(CrewButtonStyle(accent: accent))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: Lista de restos

    private enum Line: Identifiable {
        case app
        case heading(LeftoverConfidence, count: Int, bytes: Int)
        case item(Leftover)

        var id: String {
            switch self {
            case .app: return "app"
            case .heading(let level, _, _): return "h-" + level.rawValue
            case .item(let leftover): return leftover.path
            }
        }
    }

    private var lines: [Line] {
        var result: [Line] = [.app]
        for group in flow.groups {
            result.append(.heading(group.confidence, count: group.items.count, bytes: group.items.reduce(0) { $0 + ($1.sizeBytes ?? 0) }))
            result.append(contentsOf: group.items.map(Line.item))
        }
        return result
    }

    private var list: some View {
        let all = lines
        // `ImageRenderer` no dibuja `ScrollView`: en las capturas se corta en una fila entera.
        let shown = staticRender ? Array(all.prefix(Self.staticLines)) : all
        let content = LazyVStack(spacing: 0) { ForEach(shown) { line in row(line) } }
        return Group {
            if staticRender {
                VStack(spacing: 0) {
                    content
                    if shown.count < all.count {
                        Text("+\(all.count - shown.count) más (la lista se desplaza)").font(Typography.secondary)
                            .foregroundStyle(Theme.muted).frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                            .padding(.horizontal, 10)
                    }
                }
            } else {
                ScrollView { content }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: staticRender ? nil : listHeight(all))
        .background(Theme.background)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    static let staticLines = 9

    /// Alto de la lista: lo que ocupa si cabe, y `maxListHeight` si no (entonces se desplaza).
    private func listHeight(_ lines: [Line]) -> CGFloat {
        let natural = lines.reduce(CGFloat(0)) { sum, line in
            if case .item = line { return sum + Self.rowHeight + 6 }
            if case .heading(let level, _, _) = line { return sum + Self.headingHeight(level) }
            return sum + Self.rowHeight
        }
        return min(natural, Self.maxListHeight)
    }

    private func row(_ line: Line) -> some View {
        Group {
            switch line {
            case .app: appRow
            case .heading(let level, let count, let bytes): heading(level, count: count, bytes: bytes)
            case .item(let leftover): leftoverRow(leftover)
            }
        }
        .padding(.horizontal, 10)
    }

    private var appRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.square.fill").foregroundStyle(Theme.faint).font(.system(size: 14))
                .help("La app siempre se desinstala: es lo que pediste.")
            Text("La app «\(flow.target?.name ?? "")»").font(Typography.body).foregroundStyle(Theme.text).lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(Bytes.format(flow.appBytes)).font(Typography.figure).foregroundStyle(Theme.text)
            Color.clear.frame(width: 26)
        }
        .frame(height: Self.rowHeight)
    }

    private func heading(_ level: LeftoverConfidence, count: Int, bytes: Int) -> some View {
        let color = level == .compartido ? Theme.warning : accent
        return HStack(alignment: .center, spacing: 8) {
            if level == .compartido {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).font(.system(size: 12))
            }
            if level == .compartido {
                // El aviso de los compartidos se lee entero: es lo que evita borrar algo de otra app.
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(level.title) (\(count))").font(Typography.ui(13, semibold: true)).foregroundStyle(color)
                    Text(level.explanation).font(Typography.secondary).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("\(level.title) (\(count))").font(Typography.ui(13, semibold: true)).foregroundStyle(color)
                Text(level.explanation).font(Typography.secondary).foregroundStyle(Theme.muted).lineLimit(1)
                    .truncationMode(.tail).help(level.explanation)
            }
            Spacer(minLength: 8)
            Text(Bytes.format(bytes)).font(Typography.figure).foregroundStyle(Theme.muted)
            Button(allSelected(level) ? "Ninguno" : "Todos") { flow.setGroup(level, selected: !allSelected(level)) }
                .buttonStyle(.plain).font(Typography.ui(12, semibold: true)).foregroundStyle(color)
                .frame(width: 58, alignment: .trailing)
        }
        .frame(height: Self.headingHeight(level))
    }

    static func headingHeight(_ level: LeftoverConfidence) -> CGFloat { level == .compartido ? 56 : rowHeight }

    private func allSelected(_ level: LeftoverConfidence) -> Bool {
        flow.groups.first { $0.confidence == level }?.items.allSatisfy { flow.isSelected($0.path) } ?? false
    }

    private func leftoverRow(_ leftover: Leftover) -> some View {
        let on = flow.isSelected(leftover.path)
        return HStack(spacing: 10) {
            Button { flow.toggle(leftover.path) } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 14))
                    .foregroundStyle(on ? accent : Theme.muted)
            }
            .buttonStyle(.plain).help(on ? "Se moverá a la Papelera" : "Se queda donde está")
            VStack(alignment: .leading, spacing: 0) {
                Text((leftover.path as NSString).lastPathComponent).font(Typography.body).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.middle)
                Text(Self.shortPath(leftover.path, home: flow.home)).font(Typography.mono(10)).foregroundStyle(Theme.faint)
                    .lineLimit(1).truncationMode(.middle)
            }
            .help(leftover.path)
            Spacer(minLength: 8)
            Text(leftover.sizeBytes.map(Bytes.format) ?? "--").font(Typography.figure)
                .foregroundStyle(leftover.sizeBytes == nil ? Theme.muted : Theme.text)
            Button { actions.reveal(leftover.path) } label: {
                Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain).help("Mostrar en Finder").frame(width: 26)
        }
        .frame(height: Self.rowHeight + 6)
        .contentShape(Rectangle())
    }

    static func shortPath(_ path: String, home: String) -> String {
        path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: Resumen y confirmación

    private func summaryLine(_ leftovers: SoftwareLeftovers) -> some View {
        let total = leftovers.leftovers.count
        let noun = total == 1 ? "1 resto" : "\(total) restos"
        return HStack(spacing: 8) {
            Text("\(noun) · \(flow.selection.count) marcados")
                .font(Typography.secondary).foregroundStyle(Theme.muted)
            if total > 20 { Text("· la lista se desplaza").font(Typography.secondary).foregroundStyle(Theme.faint) }
            if flow.selectedSharedCount > 0 {
                Text("· \(flow.selectedSharedCount) compartidos marcados").font(Typography.secondary)
                    .foregroundStyle(Theme.warning)
            }
            Spacer()
            Text("Total").font(Typography.secondary).foregroundStyle(Theme.muted)
            Text(Bytes.format(flow.totalBytes)).font(Typography.mono(14, semibold: true)).foregroundStyle(Theme.text)
        }
    }

    private func excludedNote(_ excluded: [LeftoverExcluded]) -> some View {
        let names = excluded.prefix(3).map { ($0.path as NSString).lastPathComponent }.joined(separator: ", ")
        let more = excluded.count > 3 ? " y \(excluded.count - 3) más" : ""
        return Text("No se pudo mirar: \(names)\(more). Puede que haya restos ahí. Motivo: \(excluded.first?.reason ?? "desconocido")")
            .font(Typography.secondary).foregroundStyle(Theme.muted).lineLimit(2)
            .fixedSize(horizontal: false, vertical: true).help(excluded.map { "\($0.path): \($0.reason)" }.joined(separator: "\n"))
    }

    private var trashNote: some View {
        Text(
            "Todo va a la Papelera, no se borra: puedes recuperarlo desde ella o con «Deshacer» al terminar. "
                + "Crewdeck no vacía la Papelera ni cierra la app.")
            .font(Typography.secondary).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private var confirmRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Para confirmar, escribe").font(Typography.secondary).foregroundStyle(Theme.muted)
                Text(Command.uninstallPhrase).font(Typography.mono(13, semibold: true)).foregroundStyle(Theme.danger)
                phraseField
            }
            ForEach(flow.blockers.filter { $0 != UninstallFlow.runningBlocker }, id: \.self) { reason in
                Text(reason).font(Typography.secondary).foregroundStyle(Theme.warning)
            }
            if let notice = flow.notice { ErrorBanner(notice) }
            HStack(spacing: 12) {
                Spacer()
                Button("Cancelar") { flow.dismiss() }.buttonStyle(CrewButtonStyle(accent: accent))
                    .keyboardShortcut(.defaultAction)
                Button(confirmLabel) { Task { await flow.confirm() } }
                    .buttonStyle(CrewButtonStyle(accent: Theme.danger, destructive: true))
                    .disabled(!flow.canConfirm).opacity(flow.canConfirm ? 1 : 0.4)
            }
        }
    }

    private var confirmLabel: String {
        let count = 1 + flow.selection.count
        return "Desinstalar \(count == 1 ? "solo la app" : "\(count) elementos") · \(Bytes.format(flow.totalBytes))"
    }

    @ViewBuilder private var phraseField: some View {
        @Bindable var flow = flow
        if staticRender {
            Text(flow.confirmText.isEmpty ? Command.uninstallPhrase.lowercased() + "…" : flow.confirmText)
                .font(Typography.mono(13)).foregroundStyle(flow.confirmText.isEmpty ? Theme.faint : Theme.text)
                .padding(.horizontal, 8).frame(height: 28).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface2)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
        } else {
            TextField("", text: $flow.confirmText).textFieldStyle(.plain).font(Typography.mono(13))
                .foregroundStyle(Theme.text).padding(.horizontal, 8).frame(height: 28)
                .background(Theme.surface2)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .onSubmit { Task { await flow.confirm() } }
        }
    }

    // MARK: Moviendo

    private var applying: some View {
        VStack(alignment: .leading, spacing: 10) {
            TickingProgressPanel(
                title: "Moviendo a la Papelera (\(1 + flow.selection.count) elementos)…", start: flow.since ?? Date(),
                accent: accent, onCancel: { Task { await flow.cancel() } })
            Text("Cancelar para entre elemento y elemento: lo que ya se movió se queda en la Papelera.")
                .font(Typography.secondary).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Resultado

    @ViewBuilder private var result: some View {
        if let outcome = flow.outcome {
            if outcome.cancelled {
                if outcome.moved.isEmpty && outcome.failed.isEmpty && outcome.skipped.isEmpty {
                    // El núcleo murió sin escribir el informe: no se sabe qué llegó a moverse.
                    Text("Se paró entre dos elementos. Lo que ya se movió está en la Papelera: ábrela para verlo o recuperarlo. Actualizo la lista del Mayordomo.")
                        .font(Typography.secondary).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    resultSummary(outcome)
                    Text("Se paró entre dos elementos: lo movido está en la Papelera (puedes devolverlo con «Deshacer») y el resto no se tocó. Actualizo la lista del Mayordomo.")
                        .font(Typography.secondary).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    if !outcome.failed.isEmpty { failures(outcome.failed) }
                }
            } else {
                resultSummary(outcome)
                if !outcome.failed.isEmpty { failures(outcome.failed) }
            }
            if let cask = flow.homebrewCask, !outcome.moved.isEmpty, outcome.failed.isEmpty { brewNote(cask) }
            undoSection(outcome)
            HStack(spacing: 12) {
                Button("Abrir Papelera") { actions.openTrash() }.buttonStyle(CrewButtonStyle(accent: accent))
                if flow.canUndo {
                    Button("Deshacer") { Task { await flow.undo() } }.buttonStyle(CrewButtonStyle(accent: accent))
                }
                Spacer()
                Button("Cerrar") { flow.dismiss() }.buttonStyle(CrewButtonStyle(accent: accent))
                    .keyboardShortcut(.defaultAction).disabled(flow.isUndoing)
            }
        }
    }

    private func resultSummary(_ outcome: UninstallOutcome) -> some View {
        let n = outcome.moved.count
        let moved = n == 1 ? "1 elemento movido" : "\(n) elementos movidos"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: outcome.failed.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(outcome.failed.isEmpty ? Theme.ok : Theme.warning)
                Text(moved + " a la Papelera").font(Typography.ui(15, semibold: true)).foregroundStyle(Theme.text)
                Spacer()
                Text("\(Bytes.format(outcome.freedBytes)) liberados").font(Typography.mono(14, semibold: true))
                    .foregroundStyle(Theme.ok)
            }
            Text("El espacio se libera de verdad cuando vacíes la Papelera.").font(Typography.secondary)
                .foregroundStyle(Theme.muted)
            if !outcome.skipped.isEmpty {
                Text("\(outcome.skipped.count) sin tocar (ya no existían, se canceló, la app se abrió, un agente seguía cargado o dependían de uno que falló).")
                    .font(Typography.secondary).foregroundStyle(Theme.muted)
            }
        }
    }

    private func failures(_ items: [UninstallItem]) -> some View {
        let shown = Array(items.prefix(5))
        return VStack(alignment: .leading, spacing: 6) {
            Text(items.count == 1 ? "1 elemento no se pudo mover" : "\(items.count) elementos no se pudieron mover")
                .font(Typography.ui(13, semibold: true)).foregroundStyle(Theme.danger)
            ForEach(shown, id: \.path) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text((item.path as NSString).lastPathComponent).font(Typography.body).foregroundStyle(Theme.text)
                        .lineLimit(1).truncationMode(.middle)
                    Text(item.detail ?? "Sin detalle.").font(Typography.secondary).foregroundStyle(Theme.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if items.count > shown.count {
                Text("+\(items.count - shown.count) más").font(Typography.secondary).foregroundStyle(Theme.muted)
            }
            Text(UninstallFlow.needsPrivilegesHint).font(Typography.secondary).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.background)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.danger.opacity(0.6), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder private func undoSection(_ outcome: UninstallOutcome) -> some View {
        if flow.isUndoing {
            IndeterminateBar(accent: accent)
        } else if !flow.undone.isEmpty {
            let n = flow.undone.count
            Text(
                (n == 1 ? "1 elemento devuelto" : "\(n) elementos devueltos")
                    + " a su sitio. Finder no recuerda de dónde venían (no tiene «Volver a poner»), pero están donde estaban.")
                .font(Typography.secondary).foregroundStyle(Theme.ok).fixedSize(horizontal: false, vertical: true)
        } else if !outcome.moved.isEmpty {
            Text(
                "«Deshacer» devuelve cada elemento movido a su sitio original. Finder no guardará su «Volver a poner», pero a mano también vale: sácalo de la Papelera.")
                .font(Typography.secondary).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        if !flow.undoFailures.isEmpty {
            ForEach(flow.undoFailures.sorted(by: { $0.key < $1.key }), id: \.key) { path, reason in
                Text("\((path as NSString).lastPathComponent): \(reason)").font(Typography.secondary)
                    .foregroundStyle(Theme.danger).lineLimit(2)
            }
        }
    }
}
