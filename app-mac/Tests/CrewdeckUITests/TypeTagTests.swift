import CrewdeckKit
import SwiftUI
import Testing

@testable import CrewdeckUI

@Suite @MainActor struct TypeTagTests {
    @Test func hoverWithExtensionShowsExtensionAndSize() {
        let tag = TypeTag.file(Kind(category: "image", label: "IMAGEN", extension: "heic"), sizeBytes: 4_200_000)
        #expect(tag?.text == "IMAGEN")
        #expect(tag?.hover == ".heic · 4,2 MB")
        #expect(tag?.spoken == "Imagen, punto heic, 4,2 MB")
    }

    @Test func hoverWithoutExtensionShowsOnlySize() {
        let tag = TypeTag.file(Kind(category: "system", label: "SISTEMA", extension: nil), sizeBytes: 18_436)
        #expect(tag?.hover == "18 kB")
        #expect(TypeTag.file(Kind(category: "data", label: "DATOS", extension: ""), sizeBytes: 142)?.hover == "142 bytes")
    }

    @Test func nullLabelHasNoTag() {
        #expect(TypeTag.file(Kind(category: "other", label: nil, extension: "xyz"), sizeBytes: 10) == nil)
    }

    @Test func mayordomoUsesUppercasedSource() {
        let tag = TypeTag.source("Homebrew", sizeBytes: 1_200_000_000)
        #expect(tag?.text == "HOMEBREW")
        #expect(tag?.hover == "Homebrew · 1,2 GB")
        #expect(TypeTag.source("App", sizeBytes: nil)?.hover == "App")
        #expect(TypeTag.source("", sizeBytes: 5) == nil)
    }
}
