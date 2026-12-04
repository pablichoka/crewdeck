import AppKit
import CrewdeckKit
import Foundation
import Observation

/// Modelo del primer arranque (3.11): hoja de tres pasos que se puede reabrir desde Diagnóstico.
@Observable @MainActor
public final class OnboardingModel {
    public enum Step: Int, CaseIterable, Sendable {
        case about, diskAccess, mole

        public var title: String {
            switch self {
            case .about: return "Qué es Crewdeck"
            case .diskAccess: return "Acceso Completo al Disco"
            case .mole: return "Mole"
            }
        }
    }

    public static let settingsURL = DiskAccessText.settingsURL
    public static let doneKey = "crewdeck.onboarding.done"

    public let runner: any CrewdeckRunning
    public private(set) var step: Step = .about
    /// `nil` hasta la primera comprobación.
    public private(set) var access: DiskAccess?
    /// Lo que dice la sonda del ayudante `crewdeck` (`doctor`); `nil` si aún no se ha mirado.
    public private(set) var helperAccess: DiskAccess?
    /// Qué mostrar según la sonda y lo recordado (concedido antes, «ya lo di»).
    public private(set) var advice: DiskAccessAdvice = .none
    public private(set) var core: CoreStatus?
    public private(set) var coreError: Presentacion?
    public private(set) var isLoadingCore = false

    private let detector: any DiskAccessDetecting
    private let defaults: UserDefaults
    private let memory: DiskAccessMemory
    private let openURL: @MainActor (URL) -> Void

    public init(
        runner: any CrewdeckRunning,
        detector: any DiskAccessDetecting = FolderDiskAccessDetector(),
        defaults: UserDefaults = .standard,
        openURL: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.runner = runner
        self.detector = detector
        self.defaults = defaults
        memory = DiskAccessMemory(defaults: defaults)
        self.openURL = openURL
    }

    /// La hoja sale sola solo la primera vez.
    public var isFirstRun: Bool { !defaults.bool(forKey: Self.doneKey) }

    /// Banner de cada arranque: solo mientras la sonda diga que no hay acceso (o el ayudante no lo herede).
    public var needsAccessBanner: Bool { advice != .none }

    public var isFirstStep: Bool { step == .about }
    public var isLastStep: Bool { step == .mole }

    /// Orden para instalar Mole cuando `installed` es `null`.
    public var installCommand: String { ErrorPresentation.missingMoleCommand }

    public func checkAccess() {
        access = detector.detect()
        advice = memory.advice(app: access ?? .unknown, helper: helperAccess)
    }

    /// «Ya lo he dado»: se recuerda, y si la sonda sigue diciendo que no se enseña cómo repararlo.
    public func claimGranted() {
        memory.claimGranted()
        advice = memory.advice(app: access ?? .unknown, helper: helperAccess)
    }

    /// Sonda del ayudante: la comprobación `full_disk_access` de `doctor` corre dentro de `crewdeck`.
    public func checkHelperAccess() async {
        guard let outcome = try? await runner.run(.doctor, as: DoctorReport.self) else { return }
        applyHelper(outcome.data)
    }

    public func applyHelper(_ report: DoctorReport) {
        switch report.checks.first(where: { $0.id == "full_disk_access" })?.status {
        case .ok?: helperAccess = .granted
        case .warn?: helperAccess = .denied
        default: helperAccess = nil
        }
        advice = memory.advice(app: access ?? .unknown, helper: helperAccess)
    }

    public func openSettings() {
        openURL(Self.settingsURL)
    }

    public func go(to step: Step) {
        self.step = step
    }

    public func next() {
        guard let following = Step(rawValue: step.rawValue + 1) else { return }
        go(to: following)
    }

    public func back() {
        guard let previous = Step(rawValue: step.rawValue - 1) else { return }
        go(to: previous)
    }

    /// Lee `core status --json --offline`: sin red, rápido.
    public func loadMole() async {
        isLoadingCore = true
        defer { isLoadingCore = false }
        let command = Command.coreStatus(offline: true)
        do {
            core = try await runner.run(command, as: CoreStatus.self).data
            coreError = nil
        } catch let error as BridgeError {
            core = nil
            coreError = ErrorPresentation.make(error, for: command)
        } catch {
            core = nil
            coreError = ErrorPresentation.make(.launchFailed("\(error)"), for: command)
        }
    }

    /// Cierra la guía y no la vuelve a abrir sola.
    public func finish() {
        defaults.set(true, forKey: Self.doneKey)
    }
}
