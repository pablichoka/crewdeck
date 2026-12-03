import CrewdeckKit
import CrewdeckUI
import SwiftUI

@main
struct CrewdeckApp: App {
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
