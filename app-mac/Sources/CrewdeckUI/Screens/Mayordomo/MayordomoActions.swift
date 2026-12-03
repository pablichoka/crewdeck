import AppKit
import CrewdeckKit
import Observation
import SwiftUI

/// Abre el `.command` con `NSWorkspace` (LaunchServices lo lleva a Terminal). Las pruebas ponen un `Opener` falso.
struct WorkspaceOpener: Opener {
    func open(_ url: URL) throws {
        guard NSWorkspace.shared.open(url) else { throw TerminalError.cannotOpen(url.path) }
    }
}

/// «Abrir el desinstalador en Terminal…» (I-08): Crewdeck no borra apps en macOS.
@Observable @MainActor
public final class TerminalAction {
    public var launcher: TerminalLauncher
    public private(set) var error: Presentacion?
    public private(set) var opened = false

    public init(launcher: TerminalLauncher? = nil) {
        self.launcher = launcher ?? TerminalLauncher(opener: WorkspaceOpener())
    }

    public func open() {
        error = nil
        do {
            try launcher.launch()
            opened = true
        } catch let bridge as BridgeError {
            opened = false
            error = ErrorPresentation.make(bridge)
        } catch {
            opened = false
            self.error = Presentacion(
                style: .banner, severity: .danger, message: "No se pudo abrir Terminal.", hint: "\(error)", canCopyDetail: true)
        }
    }
}

/// Botón del desinstalador con la línea que explica que el borrado se confirma en Terminal.
struct MayordomoTerminalBar: View {
    let action: TerminalAction
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 14) {
                Button("Abrir el desinstalador en Terminal…") { action.open() }
                    .buttonStyle(CrewButtonStyle(accent: accent))
                Text("El borrado se confirma en Terminal. Crewdeck no borra apps por su cuenta.")
                    .font(Typography.secondary).foregroundStyle(Theme.muted)
                    // `lineLimit`: sin tope, la columna estrecha que `NavigationSplitView` prueba para medir el
                    // mínimo envolvía el texto palabra a palabra y exigía ~1170 pt de alto a la ventana.
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if action.opened {
                Text("Terminal abierta: elige y confirma allí lo que quieras desinstalar.")
                    .font(Typography.secondary).foregroundStyle(Theme.muted)
            }
            if let error = action.error { ErrorBanner(error) }
        }
    }
}
