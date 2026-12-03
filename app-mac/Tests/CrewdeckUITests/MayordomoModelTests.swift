import CrewdeckFixtures
import CrewdeckKit
import Foundation
import Testing

@testable import CrewdeckUI

@Suite @MainActor struct MayordomoModelTests {
    private func model(items: String) async throws -> MayordomoModel {
        let json = """
            {"schema_version":1,"kind":"software","os":"macos","backend":"mole","data":{"mode":"preview","needs_privileges":false,
            "items":[\(items)],"total_bytes":null}}
            """
        let dir = try fixtureDirectory(replacing: "software.json") { _ in json }
        let model = MayordomoModel(runner: FixtureRunner(directory: dir))
        await model.refresh()
        return model
    }

    private func item(_ name: String, _ size: String, source: String = "App") -> String {
        """
        {"id":"app:\(name)","name":"\(name)","source":"\(source)","size_bytes":\(size),"last_used":null,"needs_privileges":null,"status":"pending","detail":null}
        """
    }

    @Test func sortBySizeKeepsNullLast() async throws {
        let model = try await model(items: [item("Zeta", "null"), item("Pequeña", "10"), item("Grande", "5000"), item("Alfa", "null")].joined(separator: ","))
        #expect(model.visible.map(\.name) == ["Grande", "Pequeña", "Alfa", "Zeta"])
        model.sort = .name
        #expect(model.visible.map(\.name) == ["Alfa", "Grande", "Pequeña", "Zeta"])
    }

    @Test func searchIgnoresCaseAndAccents() async throws {
        let model = try await model(items: [item("Cámara Pro", "5"), item("Numbers", "7"), item("ÁRBOL", "9")].joined(separator: ","))
        model.query = "camara"
        #expect(model.visible.map(\.name) == ["Cámara Pro"])
        model.query = "ARBOL"
        #expect(model.visible.map(\.name) == ["ÁRBOL"])
        model.query = "  NUMB "
        #expect(model.visible.map(\.name) == ["Numbers"])
        model.query = "zzz"
        #expect(model.visible.isEmpty)
    }

    @Test func realSampleLoadsWithTotalAndSourceTag() async {
        let model = MayordomoModel(runner: FixtureRunner(platform: "macos"))
        await model.loadIfNeeded()
        #expect(model.phase == .loaded && model.error == nil && !model.visible.isEmpty)
        #expect(model.visible.first.flatMap { TypeTagText.label(source: $0.source) } == "APP")
    }

    @Test func errorsShowAsBanner() async {
        let model = MayordomoModel(runner: FixtureRunner(platform: "macos", overrides: [.software: "error-backend-unavailable"]))
        await model.refresh()
        #expect(model.error != nil && model.report == nil)
    }

    @Test func lastUsedOnlyWhenPresent() {
        #expect(MayordomoModel.lastUsedText(nil) == nil)
        #expect(MayordomoModel.lastUsedText(0) == nil)
        #expect(MayordomoModel.lastUsedText(1_764_000_000)?.hasPrefix("Último uso: ") == true)
    }
}
