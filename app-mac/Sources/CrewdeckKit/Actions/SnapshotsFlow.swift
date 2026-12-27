import Foundation
import Observation

/// «Limpiar» lo purgable: lista las instantáneas locales → confirmación → borrado → resultado.
@Observable @MainActor
public final class SnapshotsFlow {
    public enum Phase: Equatable, Sendable { case idle, loading, confirming, applying }

    public static let owner = "Médico"
    public static let nothing = "No hay instantáneas. El resto de lo purgable lo libera macOS solo."

    public let runner: any CrewdeckRunning
    public let lock: DestructiveLock
    public private(set) var phase: Phase = .idle
    public private(set) var summary: ConfirmSummary?
    public private(set) var notice: Presentacion?
    private var dates: [String] = []

    public init(runner: any CrewdeckRunning, lock: DestructiveLock = .shared) {
        self.runner = runner
        self.lock = lock
    }

    public var isBusy: Bool { phase == .loading || phase == .applying }

    public func begin() async {
        guard phase == .idle else { return }
        notice = nil
        phase = .loading
        let command = Command.snapshots(delete: [])
        do {
            let report = try await runner.run(command, as: SnapshotsReport.self).data
            dates = report.items.map(\.date)
            if dates.isEmpty {
                notice = Presentacion(style: .banner, severity: .info, message: Self.nothing)
                phase = .idle
            } else {
                summary = ConfirmSummary.snapshots(dates)
                phase = .confirming
            }
        } catch {
            fail(error, command)
        }
    }

    /// Único camino al borrado: desde la confirmación y con el candado libre.
    public func confirm() async {
        guard phase == .confirming else { return }
        summary = nil
        guard lock.acquire(Self.owner) else {
            notice = Presentacion(style: .banner, severity: .info, message: lock.busyMessage())
            phase = .idle
            return
        }
        defer { lock.release(Self.owner) }
        phase = .applying
        let command = Command.snapshots(delete: dates)
        do {
            let report = try await runner.run(command, as: SnapshotsReport.self).data
            notice = Self.result(report)
            phase = .idle
        } catch {
            fail(error, command)
        }
    }

    public func dismiss() {
        guard phase == .confirming else { return }
        summary = nil
        phase = .idle
    }

    public func clearNotice() { notice = nil }

    static func result(_ report: SnapshotsReport) -> Presentacion {
        let done = report.items.filter { $0.status == .done }.count
        let failed = report.items.filter { $0.status == .failed }
        var message = done == 1 ? "1 instantánea borrada" : "\(done) instantáneas borradas"
        if let free = report.freeBytes { message += " · \(Bytes.format(free)) libres ahora" }
        if failed.isEmpty { return Presentacion(style: .banner, severity: .info, message: message) }
        return Presentacion(
            style: .banner, severity: .warning, message: message + " · \(failed.count) con error",
            hint: failed.first?.detail, canCopyDetail: true)
    }

    private func fail(_ error: Error, _ command: Command) {
        notice = ErrorPresentation.make((error as? BridgeError) ?? .launchFailed("\(error)"), for: command)
        phase = .idle
    }
}
