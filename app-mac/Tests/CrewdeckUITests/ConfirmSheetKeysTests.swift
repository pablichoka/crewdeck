import AppKit
import CrewdeckFixtures
import CrewdeckKit
import SwiftUI
import Testing

@testable import CrewdeckUI

/// Teclas de la hoja de confirmación. Intro se prueba de verdad: la vista va en una ventana fuera de pantalla y se
/// le manda el evento de teclado; Esc entra por el mismo `respond(to:)` que usa `onExitCommand` (AppKit no deja
/// simular Esc ni leer el foco de SwiftUI sin sesión gráfica en primer plano). Solo cuentan llamadas de prueba.
@Suite @MainActor struct ConfirmSheetKeysTests {
    final class Calls { var confirm = 0; var cancel = 0 }

    private func sheet(_ calls: Calls) -> ConfirmSheet {
        let summary = ConfirmSummary.clean(FixturePreview.clean, previewAt: Date(), now: Date())
        return ConfirmSheet(summary: summary, accent: Theme.magenta, onConfirm: { calls.confirm += 1 }, onCancel: { calls.cancel += 1 })
    }

    @Test func returnTriggersCancelAndNeverTheDangerAction() {
        let calls = Calls()
        // QuietWindow: fuera de pantalla, sin activar la app; se da por key solo para que SwiftUI aplique atajos.
        let window = QuietWindow.make(size: CGSize(width: 600, height: 700), styleMask: [.titled], contentView: NSHostingView(rootView: sheet(calls)))
        window.keyForTests = true
        defer { window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36)!
        let handled = window.performKeyEquivalent(with: event)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        #expect(handled)
        #expect(calls.cancel == 1)
        #expect(calls.confirm == 0)
    }

    @Test func escapeAndReturnRespondWithCancelNeverWithTheDangerAction() {
        let calls = Calls()
        let view = sheet(calls)
        view.respond(to: .escape)
        view.respond(to: .returnKey)
        #expect(calls.cancel == 2)
        #expect(calls.confirm == 0)
    }
}
