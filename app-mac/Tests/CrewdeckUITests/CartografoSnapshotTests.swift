import AppKit
import CrewdeckFixtures
import CrewdeckKit
import SwiftUI
import Testing

@testable import CrewdeckUI

/// Con `CREWDECK_SNAPSHOT_OUT=<carpeta>` escribe los PNG de las pantallas con datos (los de `CrewdeckSnapshots`
/// salen sin cargar porque `ImageRenderer` no ejecuta `.task`). Sin la variable no hace nada.
@MainActor func writeSnapshot<V: View>(_ view: V, to name: String, height: CGFloat = 780) throws -> Bool {
    guard let out = ProcessInfo.processInfo.environment["CREWDECK_SNAPSHOT_OUT"] else { return false }
    _ = Fonts.register()
    let dir = URL(fileURLWithPath: out, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let framed = HStack(spacing: 0) { view }.frame(width: 960, height: height).background(Theme.background).preferredColorScheme(.dark)
    let renderer = ImageRenderer(content: framed)
    renderer.scale = 2
    guard let tiff = renderer.nsImage?.tiffRepresentation,
        let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: dir.appendingPathComponent(name))
    return true
}

@Suite @MainActor struct CartografoSnapshotTests {
    @Test func rendersContentLargeFilesAndForcedHover() async throws {
        let model = CartografoModel(runner: FixtureRunner(platform: "macos"))
        model.homeDirectory = "/Users/user"
        model.staticRender = true
        await model.open("/Users/user/Downloads")
        let screen = CartografoScreen(model: model)
        let empty = CartografoModel(runner: FixtureRunner(platform: "macos"))
        _ = try writeSnapshot(CartografoScreen(model: empty), to: "cartografo-vacio.png", height: 960)
        model.toggle(model.current!.data.entries[0].path)
        _ = try writeSnapshot(screen, to: "cartografo-contenido.png", height: 960)
        model.tab = .large
        _ = try writeSnapshot(screen, to: "cartografo-grandes.png", height: 960)
        model.tab = .entries
        model.forcedHoverPath = model.current!.data.entries.first { $0.kind.extension == "pdf" }?.path
        _ = try writeSnapshot(screen, to: "cartografo-hover.png", height: 960)
    }
}
