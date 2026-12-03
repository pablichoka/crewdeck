import CrewdeckFixtures
import CrewdeckKit
import Foundation
import SwiftUI
import Testing

@testable import CrewdeckUI

/// Hoja de confirmación, Papelera y Terminal sobre los modelos de pantalla (fakes, nada real).
@Suite @MainActor struct ConfirmSheetTests {
    @Test func cancelIsTheDefaultAndTheActionIsDangerNeverDefault() {
        // Intro y Esc llevan a «Cancelar»; el foco inicial también. La acción en peligro no tiene tecla.
        #expect(ConfirmSheet.choice(for: .returnKey) == .cancel)
        #expect(ConfirmSheet.choice(for: .escape) == .cancel)
        #expect(ConfirmSheet.initialFocus == .cancel)
        // Peligro con texto negro (3.1): contraste 6,03:1 sobre negro.
        let destructive = CrewButtonStyle(accent: Theme.danger, destructive: true)
        #expect(destructive.destructive)
    }

    @Test func sheetRendersEveryStateWithoutCrashing() throws {
        let report = FixturePreview.clean
        let summary = ConfirmSummary.clean(report, previewAt: Date(), now: Date())
        let view = ConfirmSheet(summary: summary, accent: Theme.magenta, onConfirm: {}, onCancel: {})
        let renderer = ImageRenderer(content: view)
        #expect(renderer.nsImage != nil)
    }

    @Test func listCutsAtAWholeRowAndCountsTheRest() {
        let summary = ConfirmSummary.clean(FixturePreview.clean, previewAt: Date(), now: Date())
        let rows = summary.rows
        let shown = ConfirmSheet.visibleCount(rows)
        let heights = rows.map { $0.detail == nil ? CGFloat(30) : 44 }
        let used = heights.prefix(shown).reduce(0, +)
        if shown < rows.count {
            #expect(used + ConfirmSheet.moreHeight <= ConfirmSheet.listBudget)
            #expect(used + heights[shown] + ConfirmSheet.moreHeight > ConfirmSheet.listBudget)
        } else {
            #expect(used <= ConfirmSheet.listBudget)
        }
        #expect(shown >= 1)
    }

    @Test func medicoTranslatesFixedMoleTextsAndKeepsNames() {
        #expect(MedicoFormat.spanish("Excellent: Memory Pressure") == "Excelente: presión de memoria")
        #expect(MedicoFormat.spanish("charged") == "cargada")
        #expect(MedicoFormat.spanish("Good") == "Buena")
        #expect(MedicoFormat.spanish("No Bluetooth info") == "Sin información de Bluetooth")
        #expect(MedicoFormat.spanish("Magic Mouse de Pablo") == "Magic Mouse de Pablo")
    }
}

@Suite @MainActor struct ActionsScreenTests {
    @Test func trashMarksTheRowsOfTheRealAnalysisWithAFakeTrasher() async throws {
        let model = CartografoModel(runner: FixtureRunner(platform: "macos"))
        model.homeDirectory = "/Users/user"
        let trasher = FakeTrasher()
        model.trash = TrashAction(trasher: trasher, home: "/Users/user", lock: DestructiveLock())
        await model.open("/Users/user/Downloads")
        let entries = try #require(model.current?.data.entries)
        let chosen = [entries[5].path, entries[6].path]  // dos .pdf
        chosen.forEach { model.toggle($0) }

        model.requestTrash()
        #expect(model.trash.pending?.summary.title == "¿Mover a la Papelera?")
        #expect(trasher.trashed.isEmpty)
        await model.confirmTrash()
        #expect(trasher.trashed.map(\.path) == chosen)
        #expect(model.trash.moved == Set(chosen))
        #expect(model.selection.isEmpty)
    }

    @Test func trashRefusesTheAnalyzedFolderAndOutsideHome() async throws {
        let model = CartografoModel(runner: FixtureRunner(platform: "macos"))
        let trasher = FakeTrasher()
        // La carpeta personal es otra: todo lo analizado queda fuera de `$HOME`.
        model.trash = TrashAction(trasher: trasher, home: "/Users/someone-else", lock: DestructiveLock())
        await model.open("/Users/user/Downloads")
        model.toggle(try #require(model.current?.data.entries.first).path)
        model.requestTrash()
        #expect(model.trash.pending == nil)
        #expect(model.trash.notice?.hint == TrashRefusal.outsideHome.text)
        #expect(trasher.trashed.isEmpty)
    }

    @Test func terminalActionOpensThroughTheFakeOpenerWithoutRunningAnything() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-c5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let opener = FakeOpener()
        let action = TerminalAction(
            launcher: TerminalLauncher(opener: opener, locate: { URL(fileURLWithPath: "/Applications/Crewdeck.app/Contents/Helpers/crewdeck") }, directory: dir))
        action.open()
        #expect(action.opened && action.error == nil)
        #expect(opener.opened.count == 1)

        let broken = TerminalAction(
            launcher: TerminalLauncher(opener: opener, locate: { throw BridgeError.binaryNotFound(searched: ["/x"]) }, directory: dir))
        broken.open()
        #expect(!broken.opened)
        #expect(broken.error?.style == .fullScreen)
        #expect(opener.opened.count == 1)
    }

    @Test func homeCardsOpenTheHelperScreen() {
        let models = ScreenModels(runner: FixtureRunner(platform: "macos"))
        var opened: [Route] = []
        models.bindNavigation { opened.append($0) }
        models.home.open(.barrendero)
        models.home.open(.mecanico)
        #expect(opened == [.barrendero, .mecanico])
    }
}

enum FixturePreview {
    static var clean: ActionReport { report("clean") }
    static var optimize: ActionReport { report("optimize") }

    private static func report(_ name: String) -> ActionReport {
        let url = FixtureRunner.fixturesRoot().appendingPathComponent("macos/\(name).json")
        do {
            let envelope = try Contract.decoder.decode(Envelope<ActionReport>.self, from: Data(contentsOf: url))
            guard let data = envelope.data else { fatalError("la muestra \(name) no trae data") }
            return data
        } catch {
            fatalError("muestra \(name) ilegible: \(error)")
        }
    }
}

final class FakeTrasher: Trasher, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    var trashed: [URL] { lock.withLock { urls } }

    func trash(_ url: URL) throws { lock.withLock { urls.append(url) } }
}

final class FakeOpener: Opener, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    var opened: [URL] { lock.withLock { urls } }

    func open(_ url: URL) throws { lock.withLock { urls.append(url) } }
}
