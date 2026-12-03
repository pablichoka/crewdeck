import AppKit
import CrewdeckFixtures
import CrewdeckKit
import Foundation
import SwiftUI
import Testing

@testable import CrewdeckUI

/// C8: la pantalla con datos reales (muestra anonimizada de `crewdeck software --json`) y con 300+ filas.
@Suite @MainActor struct MayordomoLayoutTests {
    private func loaded(_ sample: String) async -> MayordomoModel {
        let model = MayordomoModel(runner: FixtureRunner(platform: "macos", overrides: [.software: sample]))
        await model.refresh()
        return model
    }

    @Test func realSampleKeepsEveryRowAndNonAsciiNames() async {
        let model = await loaded("software-real")
        #expect(model.report?.items.count == 57 && model.rows.count == 57)
        #expect(model.visible.contains { $0.name.contains("\u{200E}") || $0.name.contains("Ñ") })
        #expect(model.total == model.report?.items.compactMap(\.sizeBytes).reduce(0, +))
        #expect(model.hasLastUsed == false)
        #expect(model.loadingStartedAt != nil)
    }

    @Test func longSampleHasUniqueKeysAndNullSizesLast() async throws {
        let model = await loaded("software-long")
        #expect(model.rows.count >= 300)
        #expect(Set(model.rows.map(\.key)).count == model.rows.count)
        let firstNull = try #require(model.visible.firstIndex { $0.sizeBytes == nil })
        #expect(model.visible[firstNull...].allSatisfy { $0.sizeBytes == nil })
        #expect(model.hasLastUsed)
    }

    @Test func duplicatedIdsGetDistinctRowKeys() async throws {
        let item = """
            {"id":"app:Repetida","name":"Repetida","source":"App","size_bytes":5,"last_used":null,"needs_privileges":null,"status":"pending","detail":null}
            """
        let json = """
            {"schema_version":1,"kind":"software","os":"macos","backend":"mole","data":{"mode":"preview","needs_privileges":false,
            "items":[\(item),\(item),\(item)],"total_bytes":15}}
            """
        let dir = try fixtureDirectory(replacing: "software.json") { _ in json }
        let model = MayordomoModel(runner: FixtureRunner(directory: dir))
        await model.refresh()
        #expect(model.rows.map(\.key) == ["app:Repetida", "app:Repetida#1", "app:Repetida#2"])
    }

    @Test func searchAndSortOverLongSampleStayBounded() async {
        let model = await loaded("software-long")
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for i in 0..<20 {
                model.sort = i.isMultiple(of: 2) ? .name : .size
                model.query = i.isMultiple(of: 3) ? "generica 4" : ""
            }
        }
        #expect(elapsed < .seconds(2), "ordenar y filtrar 336 filas 20 veces tardó \(elapsed)")
    }

    @Test func staticRenderOfLongSampleIsBounded() async throws {
        _ = Fonts.register()
        let model = await loaded("software-long")
        model.staticRender = true
        SnapshotMode.isActive = true
        defer { SnapshotMode.isActive = false }
        let framed = MayordomoScreen(model: model).frame(width: 960, height: 780).background(Theme.background)
        var image: NSImage?
        let elapsed = ContinuousClock().measure {
            let renderer = ImageRenderer(content: framed)
            renderer.scale = 1
            image = renderer.nsImage
        }
        #expect(image != nil)
        #expect(elapsed < .seconds(10), "el render de 336 filas tardó \(elapsed)")
    }

    @Test func listIsLazyAndScrollsInTheApp() throws {
        var url = URL(fileURLWithPath: "\(#filePath)")
        for _ in 0..<3 { url.deleteLastPathComponent() }
        let source = try String(
            contentsOf: url.appendingPathComponent("Sources/CrewdeckUI/Screens/Mayordomo/MayordomoScreen.swift"), encoding: .utf8)
        #expect(source.contains("LazyVStack") && source.contains("ScrollView { stack }"))
    }

    @Test func missingSizeIsShownAsDashes() async {
        #expect(MayordomoModel.sizeText(nil) == "--")
        #expect(MayordomoModel.sizeText(3_390_000_000) == "3,4 GB")
        let model = await loaded("software-edge")
        #expect(model.visible.contains { $0.sizeBytes == nil })
        #expect(model.hasLastUsed)
    }
}
