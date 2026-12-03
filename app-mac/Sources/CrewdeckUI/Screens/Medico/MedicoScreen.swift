import CrewdeckKit
import SwiftUI

public struct MedicoScreen: View {
    private let model: MedicoModel

    public init(model: MedicoModel) {
        self.model = model
    }

    public var body: some View {
        UnderConstruction(route: .medico)
    }
}
