import CoreGraphics
import Testing

@testable import CrewdeckUI

@Suite struct TreemapTests {
    let bounds = CGRect(x: 10, y: 20, width: 640, height: 220)
    let sizes = [50_690_086, 30_649_541, 10_247_578, 0, 6_405_356, 1_850_506, 217_685, 162_630, 18_436, 15_500, 165, 142, 0]

    @Test func areasAddUpToTheWholeAndStayInside() {
        let cells = TreemapLayout.squarify(sizes: sizes, in: bounds)
        let area = cells.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
        #expect(abs(area - Double(bounds.width * bounds.height)) <= 1)
        for cell in cells { #expect(bounds.insetBy(dx: -0.001, dy: -0.001).contains(cell.rect)) }
    }

    @Test func areasAreProportionalToSizes() {
        let cells = TreemapLayout.squarify(sizes: [300, 100, 100], in: CGRect(x: 0, y: 0, width: 100, height: 50))
        let byIndex = Dictionary(uniqueKeysWithValues: cells.map { ($0.index, Double($0.rect.width * $0.rect.height)) })
        #expect(abs(byIndex[0]! - 3000) < 1 && abs(byIndex[1]! - 1000) < 1 && abs(byIndex[2]! - 1000) < 1)
    }

    @Test func zeroAndNegativeSizesAreIgnored() {
        let cells = TreemapLayout.squarify(sizes: sizes + [-5], in: bounds)
        #expect(cells.count == sizes.filter { $0 > 0 }.count)
        #expect(!cells.contains { $0.index >= sizes.count || sizes[$0.index] == 0 })
        #expect(TreemapLayout.squarify(sizes: [0, 0], in: bounds).isEmpty)
        #expect(TreemapLayout.squarify(sizes: [], in: bounds).isEmpty)
    }

    @Test func orderIsStable() {
        let first = TreemapLayout.squarify(sizes: sizes, in: bounds)
        #expect(first == TreemapLayout.squarify(sizes: sizes, in: bounds))
        // Mayor a menor; a igualdad, el orden de entrada.
        let ties = TreemapLayout.squarify(sizes: [5, 9, 5, 5], in: bounds)
        #expect(ties.map(\.index) == [1, 0, 2, 3])
    }

    @Test func noCellOverlapsAnother() {
        let cells = TreemapLayout.squarify(sizes: sizes, in: bounds)
        for (i, a) in cells.enumerated() {
            for b in cells[(i + 1)...] {
                let overlap = a.rect.intersection(b.rect)
                #expect(overlap.isNull || overlap.width * overlap.height < 0.01)
            }
        }
    }

    @Test func familiesFollowTheCategoryTable() {
        #expect(TreemapFamily(category: "pdf", isDir: true) == .folder)
        #expect(TreemapFamily(category: "image", isDir: false) == .media)
        #expect(TreemapFamily(category: "data", isDir: false) == .code)
        #expect(TreemapFamily(category: "log", isDir: false) == .system)
        #expect(TreemapFamily(category: "other", isDir: false) == .other)
    }
}
