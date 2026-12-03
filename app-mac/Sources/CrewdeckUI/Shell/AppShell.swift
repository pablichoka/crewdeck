import CrewdeckKit
import SwiftUI

/// Todos los modelos de pantalla; los crea una vez `AppShell` (o las capturas) con el mismo `runner`.
@MainActor
public final class ScreenModels {
    public let home: HomeModel
    public let medico: MedicoModel
    public let cartografo: CartografoModel
    public let barrendero: BarrenderoModel
    public let mayordomo: MayordomoModel
    public let mecanico: MecanicoModel
    public let agentes: AgentesModel
    public let diagnostico: DiagnosticoModel
    public let onboarding: OnboardingModel

    /// `agentes`: por defecto el modelo real (no lanza nada hasta abrir la pantalla); pruebas y capturas pasan uno con falsos.
    public init(runner: any CrewdeckRunning, agentes: AgentesModel? = nil) {
        self.agentes = agentes ?? AgentesModel()
        home = HomeModel(runner: runner)
        medico = MedicoModel(runner: runner)
        cartografo = CartografoModel(runner: runner)
        barrendero = BarrenderoModel(runner: runner)
        mayordomo = MayordomoModel(runner: runner)
        mecanico = MecanicoModel(runner: runner)
        diagnostico = DiagnosticoModel(runner: runner)
        onboarding = OnboardingModel(runner: runner)
    }

    /// Las tarjetas de Inicio abren la pantalla del ayudante.
    public func bindNavigation(_ navigate: @escaping @MainActor (Route) -> Void) {
        home.onNavigate = navigate
    }

    /// ⌘R: repite la lectura de la pantalla actual.
    public func refresh(_ route: Route) async {
        switch route {
        case .home: await home.refresh()
        case .medico: await medico.refresh()
        case .cartografo: await cartografo.refresh()
        case .barrendero: await barrendero.refresh()
        case .mayordomo: await mayordomo.refresh()
        case .mecanico: await mecanico.refresh()
        case .agentes: await agentes.refresh()
        case .diagnostico: await diagnostico.refresh()
        }
    }
}

/// Contenido de cada ruta.
public struct RouteContent: View {
    let route: Route
    let models: ScreenModels

    public init(route: Route, models: ScreenModels) {
        self.route = route
        self.models = models
    }

    public var body: some View {
        Group {
            switch route {
            case .home: HomeScreen(model: models.home)
            case .medico: MedicoScreen(model: models.medico)
            case .cartografo: CartografoScreen(model: models.cartografo)
            case .barrendero: BarrenderoScreen(model: models.barrendero)
            case .mayordomo: MayordomoScreen(model: models.mayordomo)
            case .mecanico: MecanicoScreen(model: models.mecanico)
            case .agentes: AgentesScreen(model: models.agentes)
            case .diagnostico: DiagnosticoScreen(model: models.diagnostico)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

/// Barra lateral de 220 pt (3.5): marca, Inicio, cinco ayudantes con su punto de neón y Diagnóstico abajo.
/// Sin `List`: así también se dibuja con `ImageRenderer` en las capturas.
public struct Sidebar: View {
    @Binding var selection: Route

    public static let width: CGFloat = 220

    /// `true` en la ventana real: sin fondo propio, para que se vea el material translúcido nativo de la
    /// columna lateral de `NavigationSplitView` (liquid glass) y con el hueco de la barra de título a cargo
    /// de la zona segura. `false` en capturas con `ImageRenderer`, que no pintan material.
    let glass: Bool

    public init(selection: Binding<Route>, glass: Bool = false) {
        _selection = selection
        self.glass = glass
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("CREWDECK")
                .font(Typography.mono(13, semibold: true))
                .tracking(13 * 0.3)
                .foregroundStyle(Theme.green)
                .padding(.horizontal, 12)
                .padding(.top, glass ? 8 : 28)
                .padding(.bottom, 20)
            row(.home)
            ForEach(Route.helpers) { row($0) }
            Spacer(minLength: 0)
            row(.agentes)
            row(.diagnostico)
                .padding(.bottom, 14)
        }
        .padding(.horizontal, 10)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background { if !glass { Theme.surface } }
    }

    private func row(_ route: Route) -> some View {
        let selected = selection == route
        return Button {
            selection = route
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(Route.helpers.contains(route) || route == .home || route == .agentes ? route.accent : Theme.muted)
                    .frame(width: 8, height: 8)
                    .neonGlow(selected ? route.accent : .clear)
                Text(route.title)
                    .font(Typography.body)
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(route.shortcutLabel)
                    .font(Typography.mono(11))
                    .foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(selected ? Theme.surface2.opacity(glass ? 0.6 : 1) : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? route.accent : .clear, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(route.shortcut, modifiers: .command)
        .accessibilityLabel(route.title)
    }
}

/// La ventana de la app: `NavigationSplitView` con la barra lateral y la pantalla elegida.
public struct AppShell: View {
    @State private var route: Route
    @State private var models: ScreenModels

    public init(runner: any CrewdeckRunning) {
        _route = State(initialValue: .home)
        _models = State(initialValue: ScreenModels(runner: runner))
    }

    /// Pruebas y capturas: mismos modelos ya cargados y ruta inicial elegida.
    public init(models: ScreenModels, route: Route) {
        _route = State(initialValue: route)
        _models = State(initialValue: models)
    }

    public var body: some View {
        NavigationSplitView {
            Sidebar(selection: $route, glass: true)
                .navigationSplitViewColumnWidth(Sidebar.width)
        } detail: {
            RouteContent(route: route, models: models)
                .toolbarBackground(.hidden, for: .windowToolbar)
                .navigationTitle("")
        }
        .modifier(BlackWindowBackground())
        .background(WindowChromeView())
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .tint(route.accent)
        .onAppear {
            let selection = $route
            models.bindNavigation { selection.wrappedValue = $0 }
        }
        .overlay {
            // ⌘R repite la lectura de la pantalla actual.
            Button("Actualizar") { Task { await models.refresh(route) } }
                .keyboardShortcut("r", modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
        }
    }
}

/// Misma composición que `AppShell` sin `NavigationSplitView` (AppKit no se dibuja con `ImageRenderer`).
public struct ShellFrame: View {
    let route: Route
    let models: ScreenModels

    public init(route: Route, models: ScreenModels) {
        self.route = route
        self.models = models
    }

    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(selection: .constant(route))
            Rectangle().fill(Theme.border).frame(width: 1)
            RouteContent(route: route, models: models)
        }
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }
}
