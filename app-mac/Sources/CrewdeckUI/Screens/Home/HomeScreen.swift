import CrewdeckKit
import SwiftUI

public struct HomeScreen: View {
    private let model: HomeModel

    public init(model: HomeModel) {
        self.model = model
    }

    public var body: some View {
        UnderConstruction(route: .home)
    }
}
