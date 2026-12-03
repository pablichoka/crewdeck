import CrewdeckKit
import SwiftUI

public struct DiagnosticoScreen: View {
    private let model: DiagnosticoModel

    public init(model: DiagnosticoModel) {
        self.model = model
    }

    public var body: some View {
        UnderConstruction(route: .diagnostico)
    }
}
