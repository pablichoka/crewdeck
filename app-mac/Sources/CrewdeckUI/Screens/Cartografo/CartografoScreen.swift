import CrewdeckKit
import SwiftUI

public struct CartografoScreen: View {
    private let model: CartografoModel

    public init(model: CartografoModel) {
        self.model = model
    }

    public var body: some View {
        UnderConstruction(route: .cartografo)
    }
}
