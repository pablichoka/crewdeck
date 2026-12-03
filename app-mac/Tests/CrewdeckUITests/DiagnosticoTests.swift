import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

@Suite @MainActor struct DiagnosticoTests {
    @Test func exit8IsShownAsAReportWithWarnings() async {
        let model = DiagnosticoModel(runner: FixtureRunner(platform: "macos"))
        await model.refresh()
        #expect(model.doctorError == nil)
        #expect(model.reportExitCode == 8)
        #expect(model.report?.checks.count == 17)
        #expect(model.report?.summary.warn == 1)
        #expect(model.health == .warning)
        #expect(model.exitNotice?.severity == .warning)
        #expect(model.core != nil && model.coreError == nil)
    }

    @Test func exit9IsShownAsAReportWithErrors() async {
        let model = DiagnosticoModel(
            runner: FixtureRunner(platform: "macos", overrides: [.doctor: "manual-doctor-errors"]))
        await model.refresh()
        #expect(model.doctorError == nil)
        #expect(model.reportExitCode == 9)
        #expect(model.health == .error)
        #expect(model.exitNotice?.severity == .danger)
        #expect(model.report?.summary.error ?? 0 > 0)
    }

    @Test func linuxReportLoads() async {
        let model = DiagnosticoModel(runner: FixtureRunner(platform: "linux"))
        await model.refresh()
        #expect(model.report != nil && model.doctorError == nil)
    }

    @Test func plainTextReportHasEveryCheckAndTheMoleLines() async {
        var copied: String?
        let model = DiagnosticoModel(
            runner: FixtureRunner(platform: "macos"), onboarding: OnboardingModel(runner: FixtureRunner()),
            copy: { copied = $0 })
        await model.refresh()
        model.copyReport()
        let text = try! #require(copied)
        for check in model.report?.checks ?? [] { #expect(text.contains(check.id), "\(check.id)") }
        #expect(text.contains("[aviso] mole_located"))
        #expect(text.contains("Pista: quita CREWDECK_MOLE"))
        #expect(text.contains("Mole instalado: no (crewdeck core update --from <carpeta>)"))
        #expect(!text.contains("—") && !text.contains("–"))
    }

    @Test func installedMoleShowsVersionPreviousAndSource() async {
        let model = DiagnosticoModel(
            runner: FixtureRunner(platform: "macos", overrides: [.coreStatus(offline: true): "manual-core-status-installed"]))
        await model.refresh()
        #expect(model.moleLines.contains { $0.contains("Mole instalado: 1.75.0") })
        #expect(model.moleLines.contains { $0.contains("Origen: github:user/crewdeck") })
    }

    @Test func aFailingCoreStatusDoesNotHideTheDoctorReport() async {
        let model = DiagnosticoModel(
            runner: FixtureRunner(platform: "macos", overrides: [.coreStatus(offline: true): "error-backend-failed"]))
        await model.refresh()
        #expect(model.report != nil)
        #expect(model.core == nil && model.coreError != nil)
    }

    @Test func statusNames() {
        #expect(DiagnosticoModel.statusText(.ok) == "bien")
        #expect(DiagnosticoModel.statusText(.skipped) == "omitida")
    }
}
