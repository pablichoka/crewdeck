import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

final class CountingRunner: CrewdeckRunning, @unchecked Sendable {
    private let inner: FixtureRunner
    private let lock = NSLock()
    private var commands: [Command] = []

    init(_ inner: FixtureRunner) { self.inner = inner }

    var calls: [Command] { lock.withLock { commands } }

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        lock.withLock { commands.append(command) }
        return try await inner.run(command, as: type)
    }

    func cancel(_ command: Command) async {}
}

@MainActor final class FakeFinder: FinderRevealing {
    var revealed: [URL] = []
    func reveal(_ urls: [URL]) { revealed += urls }
}

/// Copia las muestras de `macos` a una carpeta de scratch cambiando una de ellas.
func fixtureDirectory(replacing name: String, _ transform: (String) -> String) throws -> URL {
    let source = FixtureRunner.fixturesRoot().appendingPathComponent("macos")
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-c4-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for file in try FileManager.default.contentsOfDirectory(atPath: source.path) {
        try FileManager.default.copyItem(at: source.appendingPathComponent(file), to: dir.appendingPathComponent(file))
    }
    let target = dir.appendingPathComponent(name)
    try transform(String(contentsOf: target, encoding: .utf8)).write(to: target, atomically: true, encoding: .utf8)
    return dir
}

@Suite @MainActor struct CartografoModelTests {
    @Test func firstAnalysisIsNotLaunchedAlone() async {
        let runner = CountingRunner(FixtureRunner(platform: "macos"))
        let model = CartografoModel(runner: runner)
        #expect(model.phase == .idle && model.current == nil && runner.calls.isEmpty)
        model.homeDirectory = "/Users/user"
        await model.analyzeHome()
        #expect(runner.calls == [.analyze(path: "/Users/user")])
        #expect(model.current?.data.entries.count == 12 && model.phase == .loaded)
    }

    @Test func enteringAndGoingBackDoesNotRepeatTheAnalysis() async {
        let runner = CountingRunner(FixtureRunner(platform: "macos"))
        let model = CartografoModel(runner: runner)
        model.homeDirectory = "/Users/user"
        await model.open("/Users/user/Downloads")
        await model.open("/Users/user/Downloads/carpeta-01")
        await model.open("/Users/user/Downloads")
        #expect(runner.calls.count == 2)
        #expect(model.currentPath == "/Users/user/Downloads")
        await model.goUp()
        #expect(runner.calls.count == 3 && model.currentPath == "/Users/user")
        await model.refresh()
        #expect(runner.calls.count == 4 && runner.calls.last == .analyze(path: "/Users/user"))
    }

    @Test func partialScanIsAWarningWhenSomethingRecoverableIsMissing() async throws {
        let dir = try fixtureDirectory(replacing: "analyze.json") {
            $0.replacingOccurrences(
                of: "\"overview\":false,\"scan_status\":\"complete\"",
                with:
                    "\"overview\":false,\"unread\":[{\"path\":\"/Users/user/Downloads/x\",\"reason\":\"error\",\"detail\":null}],\"scan_status\":\"partial\""
            )
        }
        let model = CartografoModel(runner: FixtureRunner(directory: dir))
        await model.open("/Users/user/Downloads")
        #expect(model.scanNotice?.severity == .warning)
        let complete = CartografoModel(runner: FixtureRunner(platform: "macos"))
        await complete.open("/Users/user/Downloads")
        #expect(complete.scanNotice == nil)
    }

    @Test func failureKeepsThePreviousViewAndOffersRetry() async {
        let runner = FixtureRunner(platform: "macos", overrides: [.analyze(path: "/x"): "error-backend-failed"])
        let model = CartografoModel(runner: runner)
        await model.open("/Users/user/Downloads")
        await model.open("/x")
        #expect(model.error?.canRetry == true && model.failedPath == "/x")
        #expect(model.currentPath == "/Users/user/Downloads")
    }

    @Test func breadcrumbsAndParent() async {
        let model = CartografoModel(runner: FixtureRunner(platform: "macos"))
        model.homeDirectory = "/Users/user"
        await model.open("/Users/user/Downloads/a")
        #expect(model.breadcrumbs.map(\.title) == ["~", "Downloads", "a"])
        #expect(model.breadcrumbs[1].path == "/Users/user/Downloads")
        #expect(model.parentPath == "/Users/user/Downloads")
    }

    @Test func selectionSumsWithoutDuplicatesAndRevealsInFinder() async {
        let model = CartografoModel(runner: FixtureRunner(platform: "macos"))
        let finder = FakeFinder()
        model.finder = finder
        await model.open("/Users/user/Downloads")
        let entry = model.current!.data.entries[0]
        model.toggle(entry.path)
        model.toggle(entry.path)
        #expect(model.selection.isEmpty)
        model.toggle(entry.path)
        model.toggle(model.current!.data.largeFiles![0].path)
        #expect(model.selectedBytes == entry.sizeBytes + model.current!.data.largeFiles![0].sizeBytes)
        model.revealSelection()
        #expect(finder.revealed.count == 2)
    }
}
