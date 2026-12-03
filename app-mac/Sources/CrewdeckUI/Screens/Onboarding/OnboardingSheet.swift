import CrewdeckKit
import SwiftUI

public struct OnboardingSheet: View {
    private let model: OnboardingModel

    public init(model: OnboardingModel) {
        self.model = model
    }

    public var body: some View {
        UnderConstruction(title: "Primer arranque", accent: Theme.green)
    }
}
