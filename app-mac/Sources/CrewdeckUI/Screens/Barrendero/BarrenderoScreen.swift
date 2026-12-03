import CrewdeckKit
import SwiftUI

public struct BarrenderoScreen: View {
    private let model: BarrenderoModel

    public init(model: BarrenderoModel) {
        self.model = model
    }

    public var body: some View {
        UnderConstruction(route: .barrendero)
    }
}
