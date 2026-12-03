import CrewdeckKit
import SwiftUI

public struct MecanicoScreen: View {
    private let model: MecanicoModel

    public init(model: MecanicoModel) {
        self.model = model
    }

    public var body: some View {
        UnderConstruction(route: .mecanico)
    }
}
