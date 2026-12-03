import AppKit
import CrewdeckKit
import CrewdeckUI
import SwiftUI

/// Cierre protegido (I-06): con una acción destructiva en marcha, cerrar pide confirmación.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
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
    private let runner = CLIBridge()

    init() {
        Fonts.register()
    }

    var body: some Scene {
        // Una sola ventana (3.5): mínimo 960 × 640, inicial 1200 × 780; SwiftUI recuerda tamaño y posición.
        Window("Crewdeck", id: "main") {
            AppShell(runner: runner)
                .frame(minWidth: 960, minHeight: 640)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1200, height: 780)
    }
}
