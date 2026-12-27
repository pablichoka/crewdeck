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
    /// `cache`: la de disco (solo la app real; pruebas y capturas no la usan salvo que se la pasen).
    public init(runner: any CrewdeckRunning, agentes: AgentesModel? = nil, cache: ResultCache? = nil) {
        self.agentes = agentes ?? AgentesModel()
        home = HomeModel(runner: runner)
        medico = MedicoModel(runner: runner)
        cartografo = CartografoModel(runner: runner)
        barrendero = BarrenderoModel(runner: runner)
        mayordomo = MayordomoModel(runner: runner)
        mecanico = MecanicoModel(runner: runner)
        diagnostico = DiagnosticoModel(runner: runner)
        onboarding = OnboardingModel(runner: runner)
        // Cartógrafo explica los análisis parciales con el mismo estado del permiso que Inicio.
        cartografo.onboarding = home.onboarding
        // Desinstalar mueve a la Papelera: necesita el permiso en el ayudante `crewdeck`, no solo en la app.
        mayordomo.uninstall.helperAccess = { [onboarding = home.onboarding] in onboarding.helperAccess }
        home.cache = cache
        medico.cache = cache
        cartografo.cache = cache
        barrendero.flow.cache = cache
        mayordomo.cache = cache
        mecanico.flow.cache = cache
        diagnostico.cache = cache
    }

    /// Las tarjetas de Inicio abren la pantalla del ayudante.
    public func bindNavigation(_ navigate: @escaping @MainActor (Route) -> Void) {
        home.onNavigate = navigate
    }

    /// Al abrir la app: deja cada sección cargada (lo guardado al instante y lo nuevo por detrás). Solo
    /// vistas previas; lo más largo (analizar y limpiar) va al final. Sin Acceso al disco, solo la lista de apps.
    public func preload() async {
        home.onboarding.checkAccess()
        cartografo.restoreLast()
        barrendero.flow.restoreCached()
        mecanico.flow.restoreCached()
        guard home.onboarding.access != .denied else { return await mayordomo.autoload() }
        async let apps: Void = mayordomo.autoload()
        async let tasks: Void = mecanico.flow.autoload()
        _ = await (apps, tasks)
        async let disk: Void = cartografo.autoload()
        async let clean: Void = barrendero.flow.autoload()
        _ = await (disk, clean)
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
        // Guarda de tamaño: la pantalla mide EXACTAMENTE lo que deja la ventana (`GeometryReader` no tiene tamaño
        // ideal). Sin ella, una pantalla cuyo contenido pida más alto que la ventana empujaba la columna de
        // contenido fuera de la ventana y la barra lateral se quedaba vacía (F3). Lo que no cabe se recorta, no desborda.
        Group {
            if SnapshotMode.natural {
                screen  // pruebas de alto natural: se mide el contenido sin la guarda
            } else {
                GeometryReader { proxy in
                    screen
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                        .clipped()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .tipHost()
    }

    private var screen: some View {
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
    }
}

/// Barra lateral de 220 pt (3.5): marca, Inicio, cinco ayudantes, Agentes y Diagnóstico abajo; cada fila lleva su
/// monigote en miniatura a la derecha (U3).
/// Sin `List`: así también se dibuja con `ImageRenderer` en las capturas.
public struct Sidebar: View {
    @Binding var selection: Route

    public static let width: CGFloat = 220
    /// Alto de cada fila: el monigote en miniatura (32 pt) con 6 pt de aire arriba y abajo.
    public static let rowHeight: CGFloat = 44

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
        SidebarRow(route: route, selected: selection == route, glass: glass) { selection = route }
    }
}

/// Fila de la barra lateral: título a la izquierda y, a la derecha, el monigote de la sección en miniatura
/// (32 pt, sin suavizado). Sin punto de color: el sprite ya lleva el acento (brillo de neón) y el punto repetía
/// la misma información. Seleccionada: fondo, borde y brillo del acento y monigote animado; con el cursor
/// encima: fondo suave y monigote animado; en reposo el monigote va atenuado. El atajo de teclado vive en el
/// tooltip y en `keyboardShortcut`, no en la fila.
struct SidebarRow: View {
    let route: Route
    let selected: Bool
    let glass: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(route.title)
                    .font(Typography.body)
                    .foregroundStyle(Theme.text)
                Spacer()
                if let sprite = route.spriteID {
                    Monigote(id: sprite, accent: route.accent, size: Monigote.miniatureSize, animated: selected || hovered)
                        .opacity(selected || hovered ? 1 : 0.8)
                } else {
                    // Inicio: el logo vectorial de la app (no es pixel art, no se pinta con la rejilla del sprite).
                    AppIconView(size: Monigote.miniatureSize)
                        .opacity(selected || hovered ? 1 : 0.8)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: Sidebar.rowHeight)
            .background(rowBackground)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? route.accent : .clear, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .keyboardShortcut(route.shortcut, modifiers: .command)
        .accessibilityLabel(route.title)
        .help("\(route.title) · \(route.shortcutLabel)")
    }

    private var rowBackground: Color {
        if selected { return Theme.surface2.opacity(glass ? 0.6 : 1) }
        return hovered ? Theme.surface2.opacity(glass ? 0.35 : 0.6) : .clear
    }
}

/// La ventana de la app: `NavigationSplitView` con la barra lateral y la pantalla elegida.
public struct AppShell: View {
    @State private var route: Route
    @State private var models: ScreenModels
    /// Solo la app real: pruebas y capturas cargan lo suyo.
    private let preloads: Bool

    public init(runner: any CrewdeckRunning) {
        _route = State(initialValue: .home)
        let models = ScreenModels(runner: runner, cache: ResultCache.live())
        // Solo la app real: descarta la caché de Mole tras mover a la Papelera y quita de la lista lo que ya no existe.
        models.cartografo.moleCache = .live()
        models.cartografo.pathExists = { FileManager.default.fileExists(atPath: $0) }
        _models = State(initialValue: models)
        preloads = true
    }

    /// Pruebas y capturas: mismos modelos ya cargados y ruta inicial elegida.
    public init(models: ScreenModels, route: Route) {
        _route = State(initialValue: route)
        _models = State(initialValue: models)
        preloads = false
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
        .task { if preloads { await models.preload() } }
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
