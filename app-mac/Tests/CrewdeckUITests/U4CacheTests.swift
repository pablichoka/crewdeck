import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

/// Runner que responde con lo que se le da por ruta y anota cada orden (sirve para probar que NO se lanza nada).
final class U4Runner: CrewdeckRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [Command] = []
    var analyses: [String: Analyze]
    var failing: Set<String> = []

    init(analyses: [String: Analyze] = [:]) { self.analyses = analyses }

    var calls: [Command] { lock.withLock { log } }

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        lock.withLock { log.append(command) }
        guard case .analyze(let path?) = command, let data = analyses[path], !failing.contains(path),
            let value = data as? T
        else { throw BridgeError.launchFailed("sin respuesta para \(command)") }
        return Outcome(data: value, exitCode: 0)
    }

    func cancel(_ command: Command) async {}
}

private let folder = Kind(category: "folder", label: nil, extension: nil)

private func dir(_ path: String, _ size: Int, _ status: ScanStatus = .complete) -> Entry {
    Entry(
        name: (path as NSString).lastPathComponent, path: path, sizeBytes: size, isDir: true, scanStatus: status,
        kind: folder)
}

private func result(
    _ path: String, total: Int, entries: [Entry] = [], unread: [Unread] = [], status: ScanStatus? = nil
) -> Analyze {
    Analyze(
        path: path, overview: false, scanStatus: status ?? (unread.isEmpty ? .complete : .partial), totalBytes: total,
        totalFiles: 5, entries: entries, largeFiles: [], unread: unread)
}

private func scratchCache(core: String = "core-1") -> (ResultCache, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-u4-\(UUID().uuidString)")
    return (ResultCache(directory: dir, coreVersion: core), dir)
}

/// Sonda cuyo resultado cambia durante la prueba (el usuario concede el permiso a mitad de sesión).
final class U4SwitchDetector: DiskAccessDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var current: DiskAccess
    init(_ state: DiskAccess) { current = state }
    var value: DiskAccess {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
    func detect() -> DiskAccess { value }
}

@MainActor private func access(using detector: any DiskAccessDetecting) -> OnboardingModel {
    let name = "crewdeck.tests.\(UUID().uuidString)"
    let onboarding = OnboardingModel(
        runner: U4Runner(), detector: detector, defaults: UserDefaults(suiteName: name)!, openURL: { _ in })
    onboarding.checkAccess()
    return onboarding
}

@MainActor private func access(_ state: DiskAccess) -> OnboardingModel {
    let name = "crewdeck.tests.\(UUID().uuidString)"
    let onboarding = OnboardingModel(
        runner: U4Runner(), detector: FakeDiskDetector(result: state), defaults: UserDefaults(suiteName: name)!,
        openURL: { _ in })
    onboarding.checkAccess()
    return onboarding
}

@Suite @MainActor struct U4CartografoCacheTests {
    private let home = "/Users/u"

    private func partialHome() -> Analyze {
        result(
            home, total: 1000, entries: [dir("\(home)/Library", 600, .partial), dir("\(home)/Docs", 400)],
            unread: [
                Unread(path: "\(home)/Library/Mail", reason: .permission),
                Unread(path: "\(home)/Library/Messages", reason: .permission),
                Unread(path: "\(home)/Library/Gone", reason: .missing),
            ])
    }

    @Test func aNewSessionShowsTheLastResultInstantlyWithoutLaunchingTheProcess() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let runner = U4Runner(analyses: [home: partialHome()])
        let first = CartografoModel(runner: runner)
        first.cache = cache
        first.homeDirectory = home
        await first.analyzeHome()
        #expect(runner.calls.count == 1)

        let relaunch = U4Runner()
        let second = CartografoModel(runner: relaunch)
        second.cache = cache
        second.restoreLast()
        #expect(second.currentPath == home && second.current?.data.totalBytes == 1000)
        #expect(second.phase == .loaded && !second.isLoading)
        #expect(relaunch.calls.isEmpty)
        // Abrir esa misma carpeta (o volver a ella) tampoco lanza nada.
        await second.open(home)
        #expect(relaunch.calls.isEmpty)
    }

    @Test func aSubfolderAnalysedBeforeIsReadFromDiskToo() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let docs = "\(home)/Docs"
        let first = CartografoModel(runner: U4Runner(analyses: [docs: result(docs, total: 400)]))
        first.cache = cache
        await first.open(docs)
        let runner = U4Runner()
        let second = CartografoModel(runner: runner)
        second.cache = cache
        await second.open(docs)
        #expect(second.current?.data.totalBytes == 400 && runner.calls.isEmpty)
    }

    @Test func manualRefreshRescansAndOverwritesTheCache() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let runner = U4Runner(analyses: [home: result(home, total: 1)])
        let model = CartografoModel(runner: runner)
        model.cache = cache
        await model.open(home)
        runner.analyses[home] = result(home, total: 2)
        await model.refresh()
        #expect(runner.calls.count == 2 && model.current?.data.totalBytes == 2)
        #expect(cache.load(Analyze.self, screen: .cartografo, path: home)?.value.totalBytes == 2)
    }

    @Test func anOldResultIsFlaggedStaleButNeverRescannedByItself() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        cache.store(
            result(home, total: 5), screen: .cartografo, path: home, savedAt: Date().addingTimeInterval(-30 * 3600))
        cache.store(home, screen: .cartografo)
        let runner = U4Runner()
        let model = CartografoModel(runner: runner)
        model.cache = cache
        model.restoreLast()
        #expect(model.current != nil && model.isStale)
        #expect(runner.calls.isEmpty)

        let fresh = CartografoModel(runner: runner)
        cache.store(result(home, total: 5), screen: .cartografo, path: home)
        fresh.cache = cache
        fresh.restoreLast()
        #expect(!fresh.isStale)
    }

    @Test func aNewCoreOrACorruptFileMeansRescanWithoutFailing() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seed = CartografoModel(runner: U4Runner(analyses: [home: result(home, total: 1)]))
        seed.cache = cache
        await seed.open(home)

        let runner = U4Runner(analyses: [home: result(home, total: 9)])
        let upgraded = CartografoModel(runner: runner)
        upgraded.cache = ResultCache(directory: dir, coreVersion: "core-2")
        upgraded.restoreLast()
        #expect(upgraded.current == nil && upgraded.phase == .idle)
        await upgraded.open(home)
        #expect(runner.calls.count == 1 && upgraded.current?.data.totalBytes == 9)

        for url in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        where url.lastPathComponent.hasPrefix("cartografo-") {
            try? Data("basura".utf8).write(to: url)
        }
        let after = CartografoModel(runner: runner)
        after.cache = ResultCache(directory: dir, coreVersion: "core-2")
        await after.open(home)
        #expect(runner.calls.count == 2 && after.error == nil && after.current?.data.totalBytes == 9)
    }

    // MARK: Análisis parcial

    @Test func noPermissionBlamesTheFullDiskAccessAndListsTheFolders() async {
        let runner = U4Runner(analyses: [home: partialHome()])
        let model = CartografoModel(runner: runner)
        model.onboarding = access(.denied)
        await model.open(home)
        let partial = model.partial
        #expect(partial?.kind == .needsAccess)
        #expect(partial?.folders.map(\.path) == ["\(home)/Library/Mail", "\(home)/Library/Messages"])
        #expect(partial?.ignored == 1)
        #expect(partial?.message.contains("Acceso Completo al Disco") == true)
        #expect(partial?.canRetry == true && model.displayStatus == .partial)
    }

    @Test func withTheGrantInPlaceThePermissionIsNotBlamed() async {
        let runner = U4Runner(analyses: [home: partialHome()])
        let model = CartografoModel(runner: runner)
        model.onboarding = access(.granted)
        await model.open(home)
        #expect(model.partial?.kind == .systemProtected)
        #expect(model.partial?.severity == .info)
        #expect(model.partial?.message.contains("falta") == false)
        #expect(model.scanNotice?.severity == .info)
    }

    @Test func onlyMissingOrForeignFoldersMeansNoWarningAtAll() async {
        let data = result(
            home, total: 10, entries: [dir("\(home)/a", 10, .partial)],
            unread: [
                Unread(path: "\(home)/a/roto", reason: .missing),
                Unread(path: "\(home)/a/root", reason: .otherUser),
            ])
        let model = CartografoModel(runner: U4Runner(analyses: [home: data]))
        model.onboarding = access(.denied)
        await model.open(home)
        #expect(model.partial == nil && model.scanNotice == nil && model.displayStatus == .complete)
    }

    @Test func partialWithNoFolderFoundIsExplainedAsInfo() async {
        let data = result(home, total: 10, entries: [dir("\(home)/a", 10, .partial)], status: .partial)
        let model = CartografoModel(runner: U4Runner(analyses: [home: data]))
        await model.open(home)
        #expect(model.partial?.kind == .unexplained && model.partial?.canRetry == false)
    }

    @Test func retryRereadsOnlyTheFailedFoldersAndMergesTheResult() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mail = "\(home)/Library/Mail"
        let messages = "\(home)/Library/Messages"
        let runner = U4Runner(analyses: [
            home: partialHome(),
            mail: result(mail, total: 300),
            messages: result(messages, total: 50),
        ])
        let model = CartografoModel(runner: runner)
        model.cache = cache
        model.onboarding = access(.denied)
        await model.open(home)
        let before = runner.calls.count
        await model.retryUnread()
        // Solo se pidieron las dos carpetas que fallaron, no el resto del análisis.
        #expect(Array(runner.calls.dropFirst(before)) == [.analyze(path: mail), .analyze(path: messages)])
        let merged = model.current?.data
        #expect(merged?.totalBytes == 1350)
        #expect(merged?.entries.first { $0.path == "\(home)/Library" }?.sizeBytes == 950)
        #expect(merged?.unread.map(\.path) == ["\(home)/Library/Gone"])
        #expect(model.partial == nil && model.displayStatus == .complete)
        // Lo fusionado también se guardó.
        #expect(cache.load(Analyze.self, screen: .cartografo, path: home)?.value.totalBytes == 1350)
        #expect(model.retryProgress == nil)
    }

    /// Concedido el permiso, un parcial hecho antes de concederlo (en memoria o leído de disco) no sigue
    /// presentándose como «protegido por el sistema»: se marca obsoleto, con aviso y reintento.
    @Test func aPartialResultFromBeforeTheGrantIsOutdatedAndRetryClearsIt() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let mail = "\(home)/Library/Mail"
        let messages = "\(home)/Library/Messages"
        let runner = U4Runner(analyses: [
            home: partialHome(), mail: result(mail, total: 300), messages: result(messages, total: 50),
        ])
        let probe = U4SwitchDetector(.denied)
        let onboarding = access(using: probe)
        let model = CartografoModel(runner: runner)
        model.cache = cache
        model.onboarding = onboarding
        model.homeDirectory = home
        await model.analyzeHome()
        #expect(model.partial?.kind == .needsAccess)

        // El usuario concede el permiso: la sonda pasa de denegado a concedido.
        probe.value = .granted
        onboarding.checkAccess()
        let outdated = model.partial
        #expect(outdated?.kind == .outdated && outdated?.severity == .warning)
        #expect(outdated?.message.contains("anterior") == true && outdated?.canRetry == true)
        #expect(outdated?.folders.map(\.path) == [mail, messages])
        #expect(model.scanNotice?.severity == .warning)

        // Tras reiniciar la app el parcial se lee de disco y sigue obsoleto (se guardó con el permiso de entonces).
        let relaunched = CartografoModel(runner: U4Runner())
        relaunched.cache = cache
        relaunched.onboarding = onboarding
        relaunched.restoreLast()
        #expect(relaunched.partial?.kind == .outdated)

        // «Reintentar solo lo que falló» lo arregla y lo guardado ya no es obsoleto.
        await model.retryUnread()
        #expect(model.partial == nil && model.displayStatus == .complete)
        let again = CartografoModel(runner: U4Runner())
        again.cache = cache
        again.onboarding = onboarding
        again.restoreLast()
        #expect(again.partial?.kind != .outdated)
    }

    @Test func aCachedPartialWithoutAnAccessRecordCountsAsOutdatedOnceGranted() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        cache.store(partialHome(), screen: .cartografo, path: home, params: "analyze")
        cache.store(home, screen: .cartografo)
        let model = CartografoModel(runner: U4Runner())
        model.cache = cache
        model.onboarding = access(.granted)
        model.restoreLast()
        #expect(model.partial?.kind == .outdated)
        // Sin permiso concedido, el motivo sigue siendo el de siempre.
        let denied = CartografoModel(runner: U4Runner())
        denied.cache = cache
        denied.onboarding = access(.denied)
        denied.restoreLast()
        #expect(denied.partial?.kind == .needsAccess)
    }

    @Test func aResultScannedWithTheGrantStaysSystemProtected() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = CartografoModel(runner: U4Runner(analyses: [home: partialHome()]))
        first.cache = cache
        first.onboarding = access(.granted)
        first.homeDirectory = home
        await first.analyzeHome()
        let second = CartografoModel(runner: U4Runner())
        second.cache = cache
        second.onboarding = access(.granted)
        second.restoreLast()
        #expect(second.partial?.kind == .systemProtected)
    }

    @Test func aFolderThatFailsAgainStaysListed() async {
        let mail = "\(home)/Library/Mail"
        let runner = U4Runner(analyses: [home: partialHome(), mail: result(mail, total: 300)])
        let model = CartografoModel(runner: runner)
        model.onboarding = access(.denied)
        await model.open(home)
        await model.retryUnread()
        #expect(model.current?.data.totalBytes == 1300)
        #expect(model.partial?.folders.map(\.path) == ["\(home)/Library/Messages"])
    }
}

@Suite @MainActor struct U4OtherScreensCacheTests {
    @Test func mayordomoOpensFromDiskWithoutLaunchingAndRefreshStores() async throws {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seed = MayordomoModel(runner: CountingRunner(FixtureRunner(platform: "macos")))
        seed.cache = cache
        await seed.refresh()
        let count = try #require(seed.report?.items.count)

        let runner = CountingRunner(FixtureRunner(platform: "macos"))
        let reopened = MayordomoModel(runner: runner)
        reopened.cache = cache
        await reopened.loadIfNeeded()
        #expect(runner.calls.isEmpty && reopened.report?.items.count == count && reopened.loadedAt != nil)
        #expect(!reopened.isStale)
        await reopened.refresh()
        #expect(runner.calls == [.software])
    }

    @Test func aStaleMayordomoListIsFlaggedNotRescanned() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seed = MayordomoModel(runner: CountingRunner(FixtureRunner(platform: "macos")))
        await seed.refresh()
        guard let report = seed.report else {
            Issue.record("sin informe")
            return
        }
        cache.store(report, screen: .mayordomo, savedAt: Date().addingTimeInterval(-50 * 3600))
        let runner = CountingRunner(FixtureRunner(platform: "macos"))
        let model = MayordomoModel(runner: runner)
        model.cache = cache
        await model.loadIfNeeded()
        #expect(model.isStale && runner.calls.isEmpty)
    }

    @Test func previewsComeBackFromDiskButCannotBeAppliedUntilRefreshed() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seed = DestructiveFlow(helper: .clean, runner: FixtureRunner(platform: "macos"), lock: DestructiveLock())
        seed.cache = cache
        await seed.loadPreview()
        #expect(seed.canApply && !seed.previewFromCache)

        let runner = CountingRunner(FixtureRunner(platform: "macos"))
        let reopened = DestructiveFlow(helper: .clean, runner: runner, lock: DestructiveLock())
        reopened.cache = cache
        reopened.restoreCached()
        #expect(reopened.phase == .previewed && reopened.preview != nil && reopened.previewAt != nil)
        #expect(reopened.previewFromCache && !reopened.canApply && runner.calls.isEmpty)
        reopened.requestApply()
        #expect(!reopened.isConfirming)
        await reopened.loadPreview()
        #expect(reopened.canApply && !reopened.previewFromCache)
    }

    @Test func medicoAndHomePaintFromDiskFirst() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seedMedico = MedicoModel(runner: FixtureRunner(platform: "macos"))
        seedMedico.cache = cache
        await seedMedico.refresh()
        let seedHome = HomeModel(runner: FixtureRunner(platform: "macos"))
        seedHome.cache = cache
        await seedHome.refresh()

        let runner = CountingRunner(FixtureRunner(platform: "macos"))
        let medico = MedicoModel(runner: runner)
        medico.cache = cache
        medico.restoreCached()
        #expect(medico.status != nil && medico.history.isEmpty && runner.calls.isEmpty)
        // Inicio y Médico son baratos: tras pintar lo guardado, vuelven a leer.
        await medico.refresh()
        #expect(runner.calls == [.status])
    }

    @Test func clearCacheButtonEmptiesTheFolder() async {
        let (cache, dir) = scratchCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seed = MayordomoModel(runner: FixtureRunner(platform: "macos"))
        seed.cache = cache
        await seed.refresh()
        let diagnostico = DiagnosticoModel(runner: FixtureRunner(platform: "macos"))
        diagnostico.cache = cache
        diagnostico.refreshCacheSize()
        #expect(diagnostico.cacheBytes > 0)
        diagnostico.clearCache()
        #expect(diagnostico.cacheBytes == 0 && cache.load(SoftwareReport.self, screen: .mayordomo) == nil)
        #expect(diagnostico.cacheMessage?.hasPrefix("Caché borrada") == true)
    }
}
