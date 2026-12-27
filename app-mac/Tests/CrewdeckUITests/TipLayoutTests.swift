import CoreGraphics
import Testing

@testable import CrewdeckUI

@Suite struct TipLayoutTests {
    let container = CGSize(width: 900, height: 600)
    let size = CGSize(width: 200, height: 40)

    @Test func theBubbleGoesBelowAndCentred() {
        let anchor = CGRect(x: 400, y: 100, width: 40, height: 32)
        #expect(TipLayout.origin(anchor: anchor, size: size, in: container) == CGPoint(x: 320, y: 138))
    }

    @Test func itNeverLeavesTheSidesAndFlipsAtTheBottom() {
        let topRight = CGRect(x: 860, y: 20, width: 32, height: 32)
        #expect(TipLayout.origin(anchor: topRight, size: size, in: container).x == 692)
        let bottomLeft = CGRect(x: 0, y: 570, width: 20, height: 20)
        #expect(TipLayout.origin(anchor: bottomLeft, size: size, in: container) == CGPoint(x: 8, y: 524))
    }
}
