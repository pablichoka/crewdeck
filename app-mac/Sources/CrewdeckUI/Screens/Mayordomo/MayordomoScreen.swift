import CrewdeckKit
import SwiftUI

public struct MayordomoScreen: View {
    private let model: MayordomoModel

    public init(model: MayordomoModel) {
        self.model = model
    }

    public var body: some View {
        UnderConstruction(route: .mayordomo)
    }
}
