import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

@Suite @MainActor struct MecanicoTests {
    private func model(applyExit: Int, args: URL? = nil) -> MecanicoModel {
        MecanicoModel(runner: StubBridge.make(applyExit: applyExit, argsFile: args), lock: DestructiveLock())
    }

    @Test func previewGroupsTheRealSampleByDetail() async {
        let model = MecanicoModel(runner: FixtureRunner(platform: "macos"), lock: DestructiveLock())
        await model.refresh()
        #expect(model.flow.phase == .previewed)
        #expect(model.groups.map(\.kind.title) == ["Se aplicará", "Requiere atención", "Sin cambios", "Omitida", "No disponible"])
        #expect(model.groups.map(\.items.count) == [2, 1, 10, 4, 2])
        #expect(model.groups.map(\.items.count).reduce(0, +) == model.flow.preview?.items.count)
        #expect(model.flow.applyItems.map(\.id) == ["cache_refresh", "prevent_network_dsstore"])
        #expect(model.flow.summary?.title == "¿Aplicar 2 tareas?")
    }

    @Test func applyWithStub0GivesPerTaskResults() async throws {
        let args = StubBridge.argsFile()
        defer { try? FileManager.default.removeItem(at: args) }
        let model = model(applyExit: 0, args: args)
        await model.refresh()
        await model.flow.confirmApply()  // sin hoja: nada
        #expect(StubBridge.calls(args) == ["--json optimize"])
        model.flow.requestApply()
        await model.flow.confirmApply()
        #expect(StubBridge.calls(args) == ["--json optimize", "--json optimize --apply"])
        #expect(model.flow.phase == .reported)
        let report = try #require(model.flow.report)
        #expect(report.mode == .applied)
        #expect(report.items.map(\.status) == [.done, .failed, .skipped])
        #expect(report.items[1].detail == "defaults write falló")
    }

    @Test func applyWithStub3AndStub1() async throws {
        let blocked = model(applyExit: 3)
        await blocked.refresh()
        blocked.flow.requestApply()
        await blocked.flow.confirmApply()
        #expect(blocked.flow.reportExit == 3)
        #expect(blocked.flow.notice?.message == ErrorPresentation.noPrivilegesNotice)
        #expect(try #require(blocked.flow.report).items.allSatisfy { $0.detail == detailNeedsPrivileges })

        let failed = model(applyExit: 1)
        await failed.refresh()
        failed.flow.requestApply()
        await failed.flow.confirmApply()
        #expect(failed.flow.phase == .previewed)
        #expect(failed.flow.error?.canRetry == true)
    }

    @Test func cancelInPreviewCallsCancelButNotDuringApply() async {
        let runner = GatedRunner(hold: { _ in true }, overrides: [.optimize(apply: true): "manual-clean-applied-privileges"])
        let model = MecanicoModel(runner: runner, lock: DestructiveLock())
        let reading = Task { await model.refresh() }
        await waitUntil { runner.isHolding(.optimize(apply: false)) }
        #expect(model.flow.canCancel)
        await model.flow.cancelPreview()
        await reading.value
        #expect(runner.cancels == [.optimize(apply: false)])
        #expect(model.flow.phase == .idle)

        let second = Task { await model.refresh() }
        await waitUntil { runner.isHolding(.optimize(apply: false)) }
        runner.release(.optimize(apply: false))
        await second.value
        model.flow.requestApply()
        let applying = Task { await model.flow.confirmApply() }
        await waitUntil { runner.isHolding(.optimize(apply: true)) }
        #expect(!model.flow.canCancel)
        await model.flow.cancelPreview()
        #expect(runner.cancels == [.optimize(apply: false)])
        runner.release(.optimize(apply: true))
        await applying.value
    }
}
