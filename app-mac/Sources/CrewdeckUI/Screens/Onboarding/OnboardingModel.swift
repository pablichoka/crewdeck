import AppKit
import CrewdeckKit
import Foundation
import Observation

/// Estado del Acceso Completo al Disco (3.11).
public enum DiskAccess: Sendable, Equatable {
    case granted
    case denied
}

/// Detecta el Acceso Completo al Disco. Va detrás de un protocolo para probar los dos casos sin tocar TCC.
public protocol DiskAccessDetecting: Sendable {
    func detect() -> DiskAccess
}

/// Heurística de 3.11: intentar abrir en lectura `~/Library/Application Support/com.apple.TCC/TCC.db`, que
/// TCC protege. Si se abre, hay acceso; con cualquier error se da por denegado. Pendiente de validar en una
/// cuenta real (R14).
public struct TCCDiskAccessDetector: DiskAccessDetecting {
    public let path: String

    public init(
        path: String = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
    ) {
        self.path = path
    }

    public func detect() -> DiskAccess {
        guard let handle = FileHandle(forReadingAtPath: path) else { return .denied }
        try? handle.close()
        return .granted
    }
}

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

    public static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    public static let doneKey = "crewdeck.onboarding.done"

    public let runner: any CrewdeckRunning
    public private(set) var step: Step = .about
    /// `nil` hasta la primera comprobación.
    public private(set) var access: DiskAccess?
    public private(set) var core: CoreStatus?
    public private(set) var coreError: Presentacion?
    public private(set) var isLoadingCore = false

    private let detector: any DiskAccessDetecting
    private let defaults: UserDefaults
    private let openURL: @MainActor (URL) -> Void

    public init(
        runner: any CrewdeckRunning,
        detector: any DiskAccessDetecting = TCCDiskAccessDetector(),
        defaults: UserDefaults = .standard,
        openURL: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.runner = runner
        self.detector = detector
        self.defaults = defaults
        self.openURL = openURL
    }

    /// La hoja sale sola solo la primera vez.
    public var isFirstRun: Bool { !defaults.bool(forKey: Self.doneKey) }

    /// Banner de cada arranque: el permiso puede perderse al reinstalar (1.4.7).
    public var needsAccessBanner: Bool { access == .denied }

    public var isFirstStep: Bool { step == .about }
    public var isLastStep: Bool { step == .mole }

    /// Orden para instalar Mole cuando `installed` es `null`.
    public var installCommand: String { ErrorPresentation.missingMoleCommand }

    public func checkAccess() {
        access = detector.detect()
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
