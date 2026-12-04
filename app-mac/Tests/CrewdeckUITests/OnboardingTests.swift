import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

struct FakeDiskDetector: DiskAccessDetecting {
    let result: DiskAccess
    func detect() -> DiskAccess { result }
}

@Suite @MainActor struct OnboardingTests {
    private func defaults() -> UserDefaults {
        let name = "crewdeck.tests.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        store.removePersistentDomain(forName: name)
        return store
    }

    private func model(
        _ access: DiskAccess, overrides: [Command: String] = [:], store: UserDefaults? = nil,
        opened: OpenedURLs = OpenedURLs()
    ) -> OnboardingModel {
        OnboardingModel(
            runner: FixtureRunner(platform: "macos", overrides: overrides), detector: FakeDiskDetector(result: access),
            defaults: store ?? defaults(), openURL: { opened.urls.append($0) })
    }

    @Test func grantedAndDenied() {
        let granted = model(.granted)
        #expect(granted.access == nil && !granted.needsAccessBanner)
        granted.checkAccess()
        #expect(granted.access == .granted && !granted.needsAccessBanner)

        let denied = model(.denied)
        denied.checkAccess()
        #expect(denied.access == .denied && denied.needsAccessBanner)
    }

    @Test func recheckPicksUpAGrantAfterTheUserFlipsTheSwitch() {
        let box = SwitchableDetector()
        let onboarding = OnboardingModel(
            runner: FixtureRunner(), detector: box, defaults: defaults(), openURL: { _ in })
        onboarding.checkAccess()
        #expect(onboarding.needsAccessBanner)
        box.set(.granted)
        onboarding.checkAccess()
        #expect(onboarding.access == .granted && !onboarding.needsAccessBanner)
    }

    @Test func openSettingsUsesTheFullDiskAccessPane() {
        let opened = OpenedURLs()
        model(.denied, opened: opened).openSettings()
        #expect(
            opened.urls.map(\.absoluteString) == [
                "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
            ])
    }

    @Test func stepsMoveWithinTheThreeSteps() {
        let onboarding = model(.granted)
        #expect(onboarding.step == .about && onboarding.isFirstStep)
        onboarding.back()
        #expect(onboarding.step == .about)
        onboarding.next()
        #expect(onboarding.step == .diskAccess)
        onboarding.next()
        #expect(onboarding.step == .mole && onboarding.isLastStep)
        onboarding.next()
        #expect(onboarding.step == .mole)
        onboarding.back()
        #expect(onboarding.step == .diskAccess)
        #expect(OnboardingModel.Step.allCases.count == 3)
    }

    @Test func firstRunOnlyUntilFinished() {
        let store = defaults()
        let first = model(.granted, store: store)
        #expect(first.isFirstRun)
        first.finish()
        #expect(!model(.granted, store: store).isFirstRun)
    }

    @Test func moleStepShowsTheInstallCommandWhenNotInstalled() async {
        let onboarding = model(.granted)
        await onboarding.loadMole()
        #expect(onboarding.core != nil && onboarding.core?.installed == nil)
        #expect(onboarding.installCommand == "crewdeck core update --from <carpeta>")
        #expect(onboarding.coreError == nil)
    }

    @Test func moleStepShowsTheVersionWhenInstalled() async {
        let onboarding = model(.granted, overrides: [.coreStatus(offline: true): "manual-core-status-installed"])
        await onboarding.loadMole()
        #expect(onboarding.core?.installed?.moleVersion == "1.75.0")
    }

    @Test func moleStepErrorIsPresented() async {
        let onboarding = model(.granted, overrides: [.coreStatus(offline: true): "error-backend-unavailable"])
        await onboarding.loadMole()
        #expect(onboarding.core == nil)
        #expect(onboarding.coreError?.style == .fullScreen)
    }

    @Test func realDetectorSeparatesGrantedDeniedAndUnknown() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("fda-\(UUID().uuidString)")
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: home.appendingPathComponent("Library/Safari").path)
            try? FileManager.default.removeItem(at: home)
        }
        let probe = FolderDiskAccessDetector(home: home.path)
        // Ninguna carpeta protegida que probar: no se sabe (ni se avisa ni se da por concedido).
        #expect(probe.detect() == .unknown)
        let safari = home.appendingPathComponent("Library/Safari")
        try FileManager.default.createDirectory(at: safari, withIntermediateDirectories: true)
        #expect(probe.detect() == .granted)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: safari.path)
        #expect(probe.detect() == .denied)
    }

    // MARK: Memoria del permiso (U4)

    @Test func aGrantedProbeIsRememberedAndNeverNagsAgain() {
        let store = defaults()
        let first = model(.granted, store: store)
        first.checkAccess()
        #expect(first.advice == .none && !first.needsAccessBanner)
        #expect(DiskAccessMemory(defaults: store).probeEverGranted)
        // Mismo arranque siguiente con la sonda en «concedido»: ni hoja ni aviso.
        let second = model(.granted, store: store)
        second.checkAccess()
        #expect(!second.needsAccessBanner)
    }

    @Test func deniedAfterAnEarlierGrantExplainsHowToRepairInsteadOfAskingAsNew() {
        let store = defaults()
        model(.granted, store: store).checkAccess()
        let lost = model(.denied, store: store)
        lost.checkAccess()
        #expect(lost.advice == .repair)
        #expect(DiskAccessText.steps(.repair)?.contains("quita Crewdeck") == true)
        #expect(DiskAccessText.steps(.repair)?.contains("vuélvelo a añadir") == true)
    }

    @Test func iAlreadyGaveItIsRememberedButAProbeDeniedStillShowsTheRepairText() {
        let store = defaults()
        let user = model(.denied, store: store)
        user.checkAccess()
        #expect(user.advice == .ask)
        user.claimGranted()
        #expect(user.advice == .repair && user.needsAccessBanner)
        #expect(DiskAccessMemory(defaults: store).userClaimedGranted)
    }

    @Test func unknownProbeNeitherNagsNorGrants() {
        let unknown = model(.unknown)
        unknown.checkAccess()
        #expect(unknown.advice == .none && !unknown.needsAccessBanner)
        #expect(!DiskAccessMemory(defaults: defaults()).probeEverGranted)
    }

    @Test func helperThatDoesNotInheritTheGrantIsFlagged() throws {
        let onboarding = model(.granted)
        onboarding.checkAccess()
        func report(_ status: String) throws -> DoctorReport {
            let json = """
                {"summary":{"ok":0,"warn":0,"error":0,"skipped":0},"checks":[{"id":"full_disk_access","status":"\(status)","detail":null,"hint":null}]}
                """
            return try Contract.decoder.decode(DoctorReport.self, from: Data(json.utf8))
        }
        onboarding.applyHelper(try report("warn"))
        #expect(onboarding.helperAccess == .denied && onboarding.advice == .repairHelper)
        onboarding.applyHelper(try report("ok"))
        #expect(onboarding.helperAccess == .granted && onboarding.advice == .none)
        onboarding.applyHelper(try report("skipped"))
        #expect(onboarding.helperAccess == nil && onboarding.advice == .none)
    }
}

@MainActor final class OpenedURLs {
    var urls: [URL] = []
}

final class SwitchableDetector: DiskAccessDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var value = DiskAccess.denied
    func set(_ new: DiskAccess) { lock.withLock { value = new } }
    func detect() -> DiskAccess { lock.withLock { value } }
}
