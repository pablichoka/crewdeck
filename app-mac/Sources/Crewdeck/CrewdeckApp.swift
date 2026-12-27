import AppKit
import CrewdeckKit
import CrewdeckUI
import SwiftUI

/// Cierre protegido (I-06): con una acción destructiva en marcha, cerrar pide confirmación.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let runner = CLIBridge()

    func applicationWillTerminate(_ notification: Notification) { runner.cancelReads() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        QuitGuard.shouldQuit(lock: .shared, confirm: Self.confirm) ? .terminateNow : .terminateCancel
    }

    private static func confirm(_ message: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "¿Cerrar Crewdeck ahora?"
        alert.informativeText = message
        // El primero es el botón por defecto (Intro): seguir esperando.
        alert.addButton(withTitle: "Seguir esperando")
        alert.addButton(withTitle: "Cerrar de todos modos")
        return alert.runModal() == .alertSecondButtonReturn
    }
}

@main
struct CrewdeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    init() {
        Fonts.register()
    }

    var body: some Scene {
        // Una sola ventana (3.5): mínimo 960 × 640; el tamaño inicial deja ver sin desplazar la pantalla más alta
        // (`WindowSizing`, acotado al área visible de la pantalla); SwiftUI recuerda después el tamaño y la
        // posición que fije el usuario (`NSWindow Frame main`) y ese valor guardado manda sobre el inicial.
        Window("Crewdeck", id: "main") {
            AppShell(runner: delegate.runner)
                .frame(minWidth: WindowSizing.minimum.width, minHeight: WindowSizing.minimum.height)
                .preferredColorScheme(.dark)
        }
        .defaultSize(WindowSizing.defaultSize())
    }
}
