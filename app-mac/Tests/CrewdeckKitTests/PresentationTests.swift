import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@Suite struct PresentationTests {
    @Test func bytesLikeFinder() {
        #expect(Bytes.format(4_200_000) == "4,2 MB")
        #expect(Bytes.format(217_685) == "218 kB")
        #expect(Bytes.format(0) == "0 bytes")
        #expect(Bytes.format(1) == "1 byte")
        #expect(Bytes.format(999) == "999 bytes")
        #expect(Bytes.format(36_400_000_000) == "36,4 GB")
        #expect(Bytes.format(2_000_000) == "2 MB")
        #expect(Bytes.format(999_950) == "1 MB")
        #expect(Bytes.format(-5) == "0 bytes")
    }

    @Test func typeTagHover() {
        let heic = Kind(category: "image", label: "IMAGEN", extension: "heic")
        #expect(TypeTagText.label(heic) == "IMAGEN")
        #expect(TypeTagText.hover(heic, sizeBytes: 4_200_000) == ".heic · 4,2 MB")
        #expect(TypeTagText.hover(Kind(category: "data", label: "DATOS", extension: nil), sizeBytes: 218_000) == "218 kB")
        #expect(TypeTagText.hover(Kind(category: "folder", label: nil, extension: nil), sizeBytes: 1) == nil)
        #expect(TypeTagText.label(Kind(category: "folder", label: nil, extension: nil)) == nil)
        #expect(TypeTagText.label(source: "Homebrew") == "HOMEBREW")
        #expect(TypeTagText.hover(source: "Homebrew", sizeBytes: 3_400_000_000) == "Homebrew · 3,4 GB")
        #expect(TypeTagText.hover(source: "App", sizeBytes: nil) == "App")
    }

    @Test func labelsCoverEveryIdInTheSamples() async throws {
        let mac = FixtureRunner(platform: "macos")
        let clean = try await mac.run(.clean(apply: false), as: ActionReport.self).data
        let optimize = try await mac.run(.optimize(apply: false), as: ActionReport.self).data
        #expect(clean.items.count == 9)
        #expect(optimize.items.count == 19)
        for item in clean.items + optimize.items {
            #expect(Labels.name(for: item) != item.label, "sin traducción para \(item.id)")
        }
        #expect(Labels.name(id: "algo_nuevo", label: "Something new") == "Something new")
    }

    private func make(_ kind: String, _ command: Command? = nil) -> Presentacion {
        ErrorPresentation.make(body: ErrorBody(kind: kind, message: "mensaje"), for: command)
    }

    @Test func errorTableRows() {
        // 3: necesita permisos → aviso
        let privileges = make("needs_privileges")
        #expect(privileges.severity == .warning && privileges.message == ErrorPresentation.noPrivilegesNotice)
        // 4: informativo, con pista de actualizar Mole solo en clean y optimize
        let unsupported = make("unsupported_on_platform", .clean(apply: false))
        #expect(unsupported.severity == .info && unsupported.hint == "Actualiza Mole con `crewdeck core update`")
        #expect(make("not_implemented", .software).hint == nil)
        #expect(make("unsupported_on_platform", .optimize(apply: true)).hint != nil)
        // 1: backend_failed con Reintentar y Copiar; internal solo Copiar
        let failed = make("backend_failed")
        #expect(failed.severity == .danger && failed.canRetry && failed.canCopyDetail)
        let internalError = make("internal")
        #expect(internalError.severity == .danger && !internalError.canRetry && internalError.canCopyDetail)
        // 5: pantalla completa con la orden y enlace a Diagnóstico
        let missing = make("backend_unavailable")
        #expect(missing.style == .fullScreen && missing.hint == "crewdeck core update --from <carpeta>")
        #expect(missing.linksToDiagnostico)
        // 2: root y uso
        let root = make("run_as_root")
        #expect(root.style == .fullScreen && root.message.contains("No abras Crewdeck como root"))
        let usage = make("usage")
        #expect(usage.severity == .danger && usage.message == "Error interno de Crewdeck (uso)")
    }

    @Test func bridgeErrorRows() {
        let watchdog = ErrorPresentation.make(.watchdogTimeout(seconds: 90))
        #expect(watchdog.message == "Crewdeck no respondió en 90 s." && watchdog.severity == .danger && watchdog.canRetry)
        let incompatible = "La versión de crewdeck no es compatible con esta app."
        #expect(ErrorPresentation.make(.undecodable(detail: "x")).message == incompatible)
        #expect(ErrorPresentation.make(.incompatibleSchema(2)).message == incompatible)
        let notFound = ErrorPresentation.make(.binaryNotFound(searched: ["/a", "/b"]))
        #expect(notFound.style == .fullScreen && notFound.hint == "/a\n/b")
        #expect(ErrorPresentation.make(.cli(kind: "backend_unavailable", message: "m", exitCode: 5)).style == .fullScreen)
        #expect(ErrorPresentation.make(.cancelled).severity == .info)
        #expect(ErrorPresentation.make(.launchFailed("x")).canRetry)
    }

    @Test func reportExitCodesGiveNotices() {
        #expect(ErrorPresentation.notice(forReportExitCode: 0) == nil)
        #expect(ErrorPresentation.notice(forReportExitCode: 3)?.severity == .warning)
        #expect(ErrorPresentation.notice(forReportExitCode: 8)?.severity == .warning)
        #expect(ErrorPresentation.notice(forReportExitCode: 9)?.severity == .danger)
    }
}
