import CrewdeckKit
import SwiftUI

/// Inicio, variante B «Cubierta» (3.6): «¿Qué necesitas?» y cinco tarjetas en rejilla 3 + 2; cada una lleva
/// siempre el neón de su sección; el comando que ejecuta sale al pasar el cursor.
public struct HomeScreen: View {
    @Bindable private var model: HomeModel

    public init(model: HomeModel) {
        self.model = model
    }

    private static let gap: CGFloat = 18

    public var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text(Route.home.summary)
                        .font(Typography.homeTitle)
                        .foregroundStyle(Theme.text)
                    Spacer()
                    molePill
                    IconButton(title: "Guía de primer arranque", symbol: "questionmark", accent: Theme.muted) {
                        model.showOnboarding = true
                    }
                }
                Label("Nada se borra sin confirmar", systemImage: "checkmark.shield")
                    .font(Typography.body)
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 6)
                    .padding(.bottom, 24)
                if model.onboarding.needsAccessBanner {
                    DiskAccessNotice(model: model.onboarding).padding(.bottom, 18)
                }
                grid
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
        .frame(minHeight: 2 * 264 + Self.gap, maxHeight: 2 * 264 + Self.gap)
    }

    private func card(_ route: Route, width: CGFloat) -> some View {
        HelperCard(route: route) { model.open(route) }
            .frame(width: width, height: 264)
    }

    // MARK: Estado de Mole

    @ViewBuilder private var molePill: some View {
        if model.core != nil || model.coreError != nil {
            HStack(spacing: 8) {
                Circle().fill(model.moleReady ? Theme.ok : Theme.warning).frame(width: 8, height: 8)
                Text(model.core?.installed.map { "Mole \($0.moleVersion)" } ?? "Falta Mole")
                    .font(Typography.mono(11.5))
                    .foregroundStyle(model.moleReady ? Theme.muted : Theme.warning)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
            .tip(model.moleLine ?? model.coreError?.message ?? "")
        }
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
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                Spacer(minLength: 0)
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
        .help("crewdeck \(route.command ?? "")")
        .accessibilityLabel("\(route.title). \(route.summary)")
    }
}
