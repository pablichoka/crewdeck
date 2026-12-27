import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

/// Cada JSON de `Tests/Fixtures/crewdeck/**` se decodifica en el tipo de su contrato.
@Suite struct FixtureDecodingTests {
    static let root = FixtureRunner.fixturesRoot()

    /// Nombre de fichero (sin `.json`) → decodificador del tipo de `data`.
    static let decoders: [String: @Sendable (Data) throws -> Void] = {
        func data<T: Decodable & Sendable>(_ type: T.Type) -> @Sendable (Data) throws -> Void {
            { json in
                let envelope = try Contract.decoder.decode(Envelope<T>.self, from: json)
                #expect(envelope.schemaVersion == 1)
                #expect(envelope.data != nil)
            }
        }
        let error: @Sendable (Data) throws -> Void = { json in
            let header = try Contract.decoder.decode(EnvelopeHeader.self, from: json)
            #expect(header.kind == "error")
            #expect(header.error?.message.isEmpty == false)
        }
        return [
            "status": data(Status.self), "analyze": data(Analyze.self),
            "clean": data(ActionReport.self), "clean-applied": data(ActionReport.self),
            "optimize": data(ActionReport.self), "optimize-applied": data(ActionReport.self),
            "manual-clean-applied-privileges": data(ActionReport.self),
            "software": data(SoftwareReport.self), "manual-software-empty": data(SoftwareReport.self),
            "software-real": data(SoftwareReport.self), "software-long": data(SoftwareReport.self),
            "software-edge": data(SoftwareReport.self),
            "software-leftovers": data(SoftwareLeftovers.self), "software-uninstall": data(SoftwareUninstall.self),
            "snapshots": data(SnapshotsReport.self), "snapshots-applied": data(SnapshotsReport.self),
            "core-status": data(CoreStatus.self), "manual-core-status-installed": data(CoreStatus.self),
            "doctor": data(DoctorReport.self), "manual-doctor-errors": data(DoctorReport.self),
            "manual-core-update": data(CoreUpdate.self), "manual-core-rollback": data(CoreRollback.self),
            "error-backend-failed": error, "error-backend-unavailable": error, "error-unsupported": error,
            "manual-error-needs-privileges": error, "manual-error-run-as-root": error,
        ]
    }()

    static func allFiles() throws -> [URL] {
        let fm = FileManager.default
        var files: [URL] = []
        for platform in try fm.contentsOfDirectory(atPath: root.path).sorted() {
            let dir = root.appendingPathComponent(platform)
            for name in try fm.contentsOfDirectory(atPath: dir.path).sorted() where name.hasSuffix(".json") {
                files.append(dir.appendingPathComponent(name))
            }
        }
        return files
    }

    @Test func everySampleDecodes() throws {
        let files = try Self.allFiles()
        #expect(files.count >= 40)
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            let decode = try #require(Self.decoders[name], "sin tipo asignado para \(file.path)")
            do {
                try decode(Data(contentsOf: file))
            } catch {
                Issue.record("\(file.path): \(error)")
            }
        }
    }

    @Test func platformsCoverMacAndLinux() {
        for platform in ["macos", "linux", "linux-arch"] {
            for name in ["status", "analyze", "clean", "optimize", "software", "doctor", "core-status"] {
                let file = Self.root.appendingPathComponent("\(platform)/\(name).json")
                #expect(FileManager.default.fileExists(atPath: file.path), "falta \(file.path)")
            }
        }
    }

    @Test func statusKeepsPlatformSpecificFieldsOptional() async throws {
        let mac = try await FixtureRunner(platform: "macos").run(.status, as: Status.self).data
        #expect(mac.bluetooth != nil)
        #expect(mac.peripherals == nil)
        let linux = try await FixtureRunner(platform: "linux").run(.status, as: Status.self).data
        #expect(linux.bluetooth == nil)
        #expect(linux.topApps != nil)
    }

    @Test func fixtureRunnerReportsExitCodesAndErrors() async throws {
        let mac = FixtureRunner(platform: "macos")
        #expect(try await mac.run(.doctor, as: DoctorReport.self).exitCode == 8)
        let failing = FixtureRunner(directory: mac.directory, overrides: [.software: "error-unsupported"])
        await #expect {
            _ = try await failing.run(.software, as: SoftwareReport.self)
        } throws: { error in
            guard case .cli(let kind, _, let code)? = error as? BridgeError else { return false }
            return kind == "unsupported_on_platform" && code == 4
        }
    }
}
