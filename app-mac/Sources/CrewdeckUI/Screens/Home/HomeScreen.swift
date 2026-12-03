import CrewdeckKit
import SwiftUI

/// Inicio, variante B «Cubierta» (3.6): «¿Qué necesitas?» y cinco tarjetas en rejilla 3 + 2; cada una lleva
/// siempre el neón de su sección y el comando que ejecuta.
public struct HomeScreen: View {
    @Bindable private var model: HomeModel

    public init(model: HomeModel) {
        self.model = model
    }

    private static let gap: CGFloat = 18

    public var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                Text(Route.home.summary)
                    .font(Typography.homeTitle)
                    .foregroundStyle(Theme.text)
                Text("Elige un ayudante. Nada se borra sin una vista previa y tu confirmación.")
                    .font(Typography.ui(15))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                if model.onboarding.needsAccessBanner { accessBanner.padding(.bottom, 18) }
                grid
                footer.padding(.top, 18)
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .task { await model.start() }
        .sheet(isPresented: $model.showOnboarding) { OnboardingSheet(model: model.onboarding) }
    }

    // MARK: Rejilla 3 + 2

    private var grid: some View {
        GeometryReader { proxy in
            let width = (proxy.size.width - 2 * Self.gap) / 3
            VStack(alignment: .leading, spacing: Self.gap) {
                HStack(spacing: Self.gap) {
                    ForEach(Route.helpers.prefix(3)) { card($0, width: width) }
                }
                HStack(spacing: Self.gap) {
                    ForEach(Route.helpers.suffix(2)) { card($0, width: width) }
                }
                .padding(.leading, (width + Self.gap) / 2)
            }
        }
        .frame(minHeight: 2 * 250 + Self.gap, maxHeight: 2 * 250 + Self.gap)
    }

    private func card(_ route: Route, width: CGFloat) -> some View {
        HelperCard(route: route) { model.open(route) }
            .frame(width: width, height: 250)
    }

    // MARK: Pie y avisos

    private var footer: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.moleReady ? Theme.ok : Theme.warning)
                .frame(width: 8, height: 8)
                .opacity(model.core == nil ? 0 : 1)
            if let line = model.moleLine {
                Text(line).font(Typography.mono(11.5)).foregroundStyle(Theme.muted)
            } else if let error = model.coreError {
                Text(error.message).font(Typography.mono(11.5)).foregroundStyle(Theme.warning)
            }
            Spacer()
            Button("Guía de primer arranque") { model.showOnboarding = true }
                .buttonStyle(CrewButtonStyle(accent: Theme.muted))
        }
    }

    private var accessBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            Text("Crewdeck no tiene Acceso Completo al Disco: el análisis y la limpieza se quedarán cortos.")
                .font(Typography.secondary)
                .foregroundStyle(Theme.text)
            Spacer(minLength: 12)
            Button("Abrir Ajustes") { model.onboarding.openSettings() }
                .buttonStyle(CrewButtonStyle(accent: Theme.warning))
            Button("Comprobar") { model.onboarding.checkAccess() }
                .buttonStyle(CrewButtonStyle(accent: Theme.muted))
        }
        .padding(12)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.warning.opacity(0.6), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// Tarjeta de un ayudante: monigote arriba, nombre y atajo, descripción y comando.
struct HelperCard: View {
    let route: Route
    let action: () -> Void
    var forceHover = false
    @State private var hovering = false

    private var highlighted: Bool { hovering || forceHover }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Monigote(id: route.rawValue, accent: route.accent, size: 112, animated: highlighted)
                    .padding(.bottom, 14)
                HStack(alignment: .firstTextBaseline) {
                    Text(route.title).font(Typography.ui(22, semibold: true)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(route.shortcutLabel).font(Typography.mono(11)).foregroundStyle(Theme.faint)
                }
                Text(route.summary)
                    .font(Typography.body)
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 4)
                Spacer(minLength: 8)
                Text("crewdeck \(route.command ?? "")")
                    .font(Typography.mono(11.5))
                    .foregroundStyle(route.accent)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(route.accent.opacity(highlighted ? 1 : 0.55), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: route.accent.opacity(highlighted ? 0.3 : 0), radius: 14)
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(route.title). \(route.summary)")
    }
}
