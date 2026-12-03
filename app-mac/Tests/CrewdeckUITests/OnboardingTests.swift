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

    @Test func realDetectorSeparatesReadableFromUnreadable() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tcc-\(UUID().uuidString).db")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(TCCDiskAccessDetector(path: file.path).detect() == .granted)
        #expect(TCCDiskAccessDetector(path: file.path + ".no-existe").detect() == .denied)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        #expect(TCCDiskAccessDetector(path: file.path).detect() == .denied)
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
