import AppKit
import CrewdeckFixtures
import CrewdeckKit
import CrewdeckUI
import SwiftUI
// (RealWindow vive en CrewdeckFixtures)

// PNG de cada `Route` con `FixtureRunner` (escala 2) y de los componentes comunes.
//   CrewdeckSnapshots --out <carpeta> [--platform macos|linux|linux-arch]

func argument(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

guard let outPath = argument("--out") ?? argument("--icon").map({ URL(fileURLWithPath: $0).deletingLastPathComponent().path }) else {
    FileHandle.standardError.write(Data("uso: CrewdeckSnapshots --out <carpeta> [--platform macos] | --icon <fichero.png>\n".utf8))
    exit(2)
}
let platform = argument("--platform") ?? "macos"
let out = URL(fileURLWithPath: outPath, isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

_ = NSApplication.shared
let fonts = Fonts.register()
print("fuentes registradas: \(fonts)")

@MainActor
func render<V: View>(_ view: V, size: CGSize, scale: CGFloat = 2, to name: String) throws {
    let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
    renderer.scale = scale
    guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
        let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    else {
        throw CocoaError(.fileWriteUnknown)
    }
    let url = out.appendingPathComponent(name)
    try png.write(to: url)
    print("\(url.path) \(Int(size.width * scale)) x \(Int(size.height * scale))")
}

@MainActor
func gallery() -> some View {
    VStack(alignment: .leading, spacing: 16) {
        ErrorBanner(ErrorPresentation.make(.watchdogTimeout(seconds: 90))) {}
        ErrorBanner(ErrorPresentation.make(.cli(kind: "unsupported_on_platform", message: "`software --apply` no existe en macOS.", exitCode: 4), for: .clean(apply: false)))
        ErrorBanner(Presentacion(style: .banner, severity: .warning, message: ErrorPresentation.noPrivilegesNotice))
        ProgressPanel(title: "Revisando qué se puede limpiar", elapsed: 134, estimate: "Suele tardar 8 a 10 minutos.", accent: Theme.magenta) {}
        MissingMole(onDiagnostico: {})
            .frame(height: 260)
    }
    .padding(24)
    .background(Theme.background)
    .preferredColorScheme(.dark)
}

#if DEBUG
/// Papelera falsa: las capturas nunca mueven ficheros reales.
struct NoopTrasher: Trasher {
    func trash(_ url: URL) throws {}
}

/// Detector falso del Acceso Completo al Disco para las capturas del primer arranque.
struct FakeDetector: DiskAccessDetecting {
    let result: DiskAccess
    func detect() -> DiskAccess { result }
}

/// Cada paso del primer arranque (3.11): qué es, acceso denegado y concedido, Mole sin instalar e instalado.
@MainActor
func onboardingSnapshots() async throws {
    let defaults = UserDefaults(suiteName: "io.github.pablichoka.crewdeck.snapshots")!
    func model(_ access: DiskAccess, installed: Bool) -> OnboardingModel {
        let runner = FixtureRunner(
            platform: platform, overrides: installed ? [.coreStatus(offline: true): "manual-core-status-installed"] : [:])
        return OnboardingModel(runner: runner, detector: FakeDetector(result: access), defaults: defaults)
    }
    let size = OnboardingSheet.size
    let first = model(.denied, installed: false)
    try render(OnboardingSheet(model: first), size: size, to: "onboarding-1-que-es.png")
    first.checkAccess()
    first.go(to: .diskAccess)
    try render(OnboardingSheet(model: first), size: size, to: "onboarding-2-acceso-denegado.png")
    let granted = model(.granted, installed: false)
    granted.checkAccess()
    granted.go(to: .diskAccess)
    try render(OnboardingSheet(model: granted), size: size, to: "onboarding-2-acceso-concedido.png")
    let missing = model(.granted, installed: false)
    missing.go(to: .mole)
    await missing.loadMole()
    try render(OnboardingSheet(model: missing), size: size, to: "onboarding-3-mole-sin-instalar.png")
    let installed = model(.granted, installed: true)
    installed.go(to: .mole)
    await installed.loadMole()
    try render(OnboardingSheet(model: installed), size: size, to: "onboarding-3-mole-instalado.png")
}

/// Runner que se queda esperando en `--apply`: para dibujar el panel de progreso (nunca termina; el proceso sale al acabar).
struct HangingApplyRunner: CrewdeckRunning {
    let inner: any CrewdeckRunning

    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        if command.isDestructive { try await Task.sleep(for: .seconds(3600)) }
        return try await inner.run(command, as: type)
    }

    func cancel(_ command: Command) async {}
}

/// Frame de una pantalla suelta (barra lateral + pantalla), como en `ShellFrame` pero con el modelo que se le dé.
@MainActor
func screenFrame<V: View>(_ route: Route, _ screen: V) -> some View {
    HStack(spacing: 0) {
        Sidebar(selection: .constant(route))
        Rectangle().fill(Theme.border).frame(width: 1)
        screen
    }
    .background(Theme.background)
    .preferredColorScheme(.dark)
}

/// Pantalla con una hoja de confirmación encima (`ImageRenderer` no dibuja `.sheet`): fondo atenuado y la hoja centrada.
@MainActor
func withSheet<V: View>(_ screen: V, _ summary: ConfirmSummary, accent: Color) -> some View {
    ZStack {
        screen
        Color.black.opacity(0.55)
        ConfirmSheet(summary: summary, accent: accent, onConfirm: {}, onCancel: {})
    }
}

/// Estados de R12: Barrendero, Mecánico, Papelera del Cartógrafo y Terminal del Mayordomo, con el `crewdeck`
/// falso `destructive.sh` y fakes. Nada real.
@MainActor
func actionSnapshots() async throws {
    let size = CGSize(width: 1200, height: 780)
    func stub(_ exit: Int) -> StubRunner { StubRunner.stub("destructive", environment: ["STUB_APPLY_EXIT": "\(exit)"]) }

    // Barrendero: vista previa → hoja → informe (0) y código 3. El estado inicial es `barrendero.png`.
    let cleaner = BarrenderoModel(runner: stub(0), lock: DestructiveLock())
    await cleaner.refresh()
    try render(screenFrame(.barrendero, BarrenderoScreen(model: cleaner)), size: size, to: "barrendero-vista-previa.png")
    cleaner.flow.requestApply()
    if let summary = cleaner.flow.summary {
        try render(withSheet(screenFrame(.barrendero, BarrenderoScreen(model: cleaner)), summary, accent: Route.barrendero.accent), size: size, to: "barrendero-hoja.png")
    }
    await cleaner.flow.confirmApply()
    try render(screenFrame(.barrendero, BarrenderoScreen(model: cleaner)), size: size, to: "barrendero-informe.png")
    let blocked = BarrenderoModel(runner: stub(3), lock: DestructiveLock())
    await blocked.refresh()
    blocked.flow.requestApply()
    await blocked.flow.confirmApply()
    try render(screenFrame(.barrendero, BarrenderoScreen(model: blocked)), size: size, to: "barrendero-codigo-3.png")
    let failed = BarrenderoModel(runner: stub(1), lock: DestructiveLock())
    await failed.refresh()
    failed.flow.requestApply()
    await failed.flow.confirmApply()
    try render(screenFrame(.barrendero, BarrenderoScreen(model: failed)), size: size, to: "barrendero-error-1.png")

    // Mecánico: vista previa agrupada (muestra real), hoja y resultado.
    let mechanic = MecanicoModel(runner: stub(0), lock: DestructiveLock())
    await mechanic.refresh()
    let tall = CGSize(width: 1200, height: 1500)
    try render(screenFrame(.mecanico, MecanicoScreen(model: mechanic)), size: tall, to: "mecanico-vista-previa.png")
    mechanic.flow.requestApply()
    if let summary = mechanic.flow.summary {
        try render(withSheet(screenFrame(.mecanico, MecanicoScreen(model: mechanic)), summary, accent: Route.mecanico.accent), size: size, to: "mecanico-hoja.png")
    }
    await mechanic.flow.confirmApply()
    try render(screenFrame(.mecanico, MecanicoScreen(model: mechanic)), size: size, to: "mecanico-resultado.png")

    // Papelera del Cartógrafo: selección de la muestra real y Trasher falso (no se ejecuta).
    let map = CartografoModel(runner: FixtureRunner(platform: platform))
    map.homeDirectory = "/Users/user"
    map.staticRender = true
    await map.open("/Users/user/Downloads")
    if let entries = map.current?.data.entries, entries.count > 6 {
        map.toggle(entries[5].path)
        map.toggle(entries[6].path)
        map.trash = TrashAction(trasher: NoopTrasher(), home: "/Users/user", lock: DestructiveLock())
        map.requestTrash()
        if let summary = map.trash.pending?.summary {
            try render(withSheet(screenFrame(.cartografo, CartografoScreen(model: map)), summary, accent: Route.cartografo.accent), size: CGSize(width: 1200, height: 960), to: "cartografo-papelera-hoja.png")
        }
    }

    // Mayordomo con el botón de Terminal (lista ya cargada, sin `ScrollView`).
    let butler = MayordomoModel(runner: FixtureRunner(platform: platform))
    butler.staticRender = true
    await butler.refresh()
    try render(screenFrame(.mayordomo, MayordomoScreen(model: butler)), size: size, to: "mayordomo-terminal.png")

    // Progreso de `--apply`: sin «Cancelar». Va el último: la tarea de `--apply` no termina.
    let sweeping = BarrenderoModel(runner: HangingApplyRunner(inner: stub(0)), lock: DestructiveLock())
    await sweeping.refresh()
    sweeping.flow.requestApply()
    let applying = Task { await sweeping.flow.confirmApply() }
    while sweeping.flow.phase != .applying { try await Task.sleep(for: .milliseconds(20)) }
    try render(screenFrame(.barrendero, BarrenderoScreen(model: sweeping)), size: size, to: "barrendero-progreso.png")
    applying.cancel()
}
#endif

#if DEBUG
/// Runner que se queda leyendo `software`: para dibujar el estado de carga.
struct HangingSoftwareRunner: CrewdeckRunning {
    func run<T: Decodable & Sendable>(_ command: Command, as type: T.Type) async throws -> Outcome<T> {
        try await Task.sleep(for: .seconds(3600))
        throw CancellationError()
    }

    func cancel(_ command: Command) async {}
}

/// Captura de una vista dentro de una `NSWindow` real: a diferencia de `ImageRenderer` pinta `ScrollView` y
/// `TextField` de AppKit, como la app (la captura de la ventana de `Crewdeck.app` exige teclear ⌘4).
@MainActor
func renderWindow<V: View>(_ view: V, size: CGSize, to name: String) async throws {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).preferredColorScheme(.dark))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    window.orderFrontRegardless()
    try await Task.sleep(for: .milliseconds(700))
    host.layoutSubtreeIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds),
        let png = { host.cacheDisplay(in: host.bounds, to: rep); return rep.representation(using: .png, properties: [:]) }()
    else { throw CocoaError(.fileWriteUnknown) }
    let url = out.appendingPathComponent(name)
    try png.write(to: url)
    window.orderOut(nil)
    print("\(url.path) (ventana) \(rep.pixelsWide) x \(rep.pixelsHigh)")
}

/// C8: cada estado de la pantalla Mayordomo con las muestras reales anonimizadas, en `ImageRenderer`
/// (`mayordomo-<estado>.png`) y en ventana real (`mayordomo-<estado>-ventana.png`).
@MainActor
func mayordomoSnapshots() async throws {
    let size = CGSize(width: 1200, height: 780)
    func model(_ sample: String?) -> MayordomoModel {
        MayordomoModel(runner: FixtureRunner(platform: platform, overrides: sample.map { [.software: $0] } ?? [:]))
    }
    func shots(_ state: String, _ m: MayordomoModel) async throws {
        m.staticRender = true
        SnapshotMode.isActive = true
        try render(screenFrame(.mayordomo, MayordomoScreen(model: m)), size: size, to: "mayordomo-\(state).png")
        m.staticRender = false
        SnapshotMode.isActive = false
        try await renderWindow(screenFrame(.mayordomo, MayordomoScreen(model: m)), size: size, to: "mayordomo-\(state)-ventana.png")
    }
    let loading = MayordomoModel(runner: HangingSoftwareRunner())
    let load = Task { await loading.refresh() }
    while loading.phase != .loading { try await Task.sleep(for: .milliseconds(20)) }
    try await shots("carga", loading)
    load.cancel()
    for (state, sample) in [
        ("normal", "software-real"), ("larga", "software-long"), ("vacio", "manual-software-empty"),
        ("error-unsupported", "error-unsupported"), ("error-privilegios", "manual-error-needs-privileges"),
        ("casos-limite", "software-edge"),
    ] {
        let m = model(sample)
        await m.refresh()
        try await shots(state, m)
    }
    let hover = model("software-real")
    await hover.refresh()
    hover.forcedHoverID = hover.visible.dropFirst(2).first?.id
    try await shots("hover", hover)
    let first = model("software-real")
    await first.refresh()
    first.forcedHoverID = first.visible.first?.id
    try await shots("hover-primera", first)
    let none = model("software-real")
    await none.refresh()
    none.query = "zzz"
    try await shots("sin-resultados", none)
    let named = model("software-long")
    await named.refresh()
    named.sort = .name
    named.query = "extraordinariamente"
    try await shots("nombre-largo", named)
}
/// Pantalla Agentes en cada estado con carpeta temporal, `crewdeck` falso, sonda falsa y registro inventado:
/// ni el `config.toml`, ni el registro, ni el `crewdeck` del usuario intervienen.
@MainActor
func agentesSnapshots() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-agentes-shots-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let bin = dir.appendingPathComponent("Crewdeck.app/Contents/Helpers/crewdeck")
    try FileManager.default.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh\n".write(to: bin, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
    let now = Int(Date().timeIntervalSince1970)
    let log = dir.appendingPathComponent("mcp-audit.log")
    let rows = [
        (now - 5400, "rejected", "crewdeck_clean_apply", "pv_a1", #"{"reason":"`confirm` debe ser exactamente «APLICAR»"}"#),
        (now - 3600, "started", "crewdeck_clean_apply", "pv_b2", "{}"),
        (now - 3590, "finished", "crewdeck_clean_apply", "pv_b2", #"{"outcome":"ok","items":9,"done":7,"skipped":2,"failed":0}"#),
        (now - 600, "started", "crewdeck_optimize_apply", "pv_c3", "{}"),
        (now - 590, "finished", "crewdeck_optimize_apply", "pv_c3", #"{"outcome":"error","error_kind":"backend_failed"}"#),
    ].map { #"{"ts":\#($0.0),"pid":4242,"event":"\#($0.1)","tool":"\#($0.2)","preview_id":"\#($0.3)","detail":\#($0.4)}"# }
    try (rows.joined(separator: "\n") + "\n").write(to: log, atomically: true, encoding: .utf8)

    func model(binary: Bool, config: String? = nil, audit: Bool = false, probe: any McpProbing) async throws -> AgentesModel {
        let configURL = dir.appendingPathComponent("config-\(UUID().uuidString)/config.toml")
        if let config {
            try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try config.write(to: configURL, atomically: true, encoding: .utf8)
        }
        let model = AgentesModel(
            locator: Locator(environment: [:], explicitBinary: binary ? bin.path : nil, bundleHelper: nil, home: dir),
            config: McpConfigFile(url: configURL),
            auditLog: McpAuditLog(url: audit ? log : dir.appendingPathComponent("vacio.log")), probe: probe)
        await model.refresh()
        return model
    }
    func shot(_ model: AgentesModel, _ name: String, height: Double = 2100) throws {
        try render(screenFrame(.agentes, AgentesScreen(model: model)), size: CGSize(width: 1200, height: height), to: "agentes-\(name).png")
    }
    let ok = StubMcpProbe(.success(StubMcpProbe.sample(withApply: false)))

    try shot(await model(binary: true, probe: ok), "1-desactivado")

    let confirming = try await model(binary: true, probe: ok)
    confirming.setAllowApply(true)
    try shot(confirming, "2-confirmando")

    let enabled = try await model(binary: true, config: "token = \"x\"\n[mcp]\nallow_apply = true\n", audit: true, probe: ok)
    try shot(enabled, "3-activado-con-aviso")

    try shot(await model(binary: false, probe: ok), "4-binario-ausente", height: 900)

    let busy = try await model(binary: true, probe: StubMcpProbe(.success(StubMcpProbe.sample(withApply: false)), delay: .seconds(3600)))
    Task { await busy.probe() }
    try await Task.sleep(for: .milliseconds(100))
    try shot(busy, "5-probando")

    let done = try await model(binary: true, config: "[mcp]\nallow_apply = true\n", audit: true, probe: StubMcpProbe(.success(StubMcpProbe.sample(withApply: true))))
    await done.probe()
    try shot(done, "6-resultado")

    let old = McpProbeError.exited(code: 2, detail: "error: unrecognized subcommand 'mcp'")
    let failed = try await model(binary: true, probe: StubMcpProbe(.failure(old)))
    await failed.probe()
    try shot(failed, "7-resultado-error")
}
#endif

/// C10: la ventana REAL (`AppShell` con `NavigationSplitView` en una `NSWindow` titulada), de cada ruta.
@MainActor
func realWindowSnapshots() async throws {
    SnapshotMode.isActive = false
    let models = ScreenModels(runner: FixtureRunner(platform: platform, overrides: [.software: "software-real"]))
    await models.home.refresh()
    await models.mayordomo.refresh()
    await models.diagnostico.refresh()
    for route in Route.allCases {
        let real = RealWindow(models: models, route: route)
        await real.settle()
        guard let png = real.bitmap()?.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        let url = out.appendingPathComponent("ventana-real-\(route.rawValue).png")
        try png.write(to: url)
        if let comp = real.compositedPNG() { try comp.write(to: out.appendingPathComponent("ventana-real-\(route.rawValue)-compuesta.png")) }
        print("\(url.path) (ventana real)")
        real.close()
    }
}

/// U4: hoja del Acceso Completo al Disco (pedir y reparar) y Cartógrafo con caché («analizado hace 26 minutos») y con
/// el aviso parcial mejorado (sin permiso, con permiso, completo). Datos de muestra: nada del Mac real.
@MainActor
func u4Snapshots() async throws {
    let folder = Kind(category: "folder", label: nil, extension: nil)
    let home = NSHomeDirectory()
    func dir(_ name: String, _ gb: Double, _ status: ScanStatus = .complete) -> Entry {
        Entry(name: name, path: "\(home)/\(name)", sizeBytes: Int(gb * 1e9), isDir: true, scanStatus: status, kind: folder)
    }
    let partial = Analyze(
        path: home, overview: false, scanStatus: .partial, totalBytes: Int(370.4e9), totalFiles: 701_551,
        entries: [
            dir("Library", 212.0, .partial), dir("Developer", 64.2), dir("Documents", 38.5), dir("Movies", 21.7),
            dir(".hermes", 14.6), dir("Downloads", 9.3), dir("Music", 0.03, .partial),
        ],
        largeFiles: [],
        unread: [
            Unread(path: "\(home)/Library/Mail", reason: .permission),
            Unread(path: "\(home)/Library/Messages", reason: .permission),
            Unread(path: "\(home)/Library/Safari", reason: .permission),
            Unread(path: "\(home)/Library/Containers/com.apple.Notes", reason: .permission),
            Unread(path: "\(home)/Music/Music", reason: .permission),
            Unread(path: "\(home)/Library/Caches/roto", reason: .missing),
        ])
    let dirCache = FileManager.default.temporaryDirectory.appendingPathComponent("crewdeck-u4-snap-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dirCache) }
    let cache = ResultCache(directory: dirCache, coreVersion: "snapshots")
    cache.store(partial, screen: .cartografo, path: home, savedAt: Date().addingTimeInterval(-26 * 60))
    cache.store(home, screen: .cartografo)

    func onboarding(_ access: DiskAccess, claimed: Bool = false) -> OnboardingModel {
        let name = "io.github.pablichoka.crewdeck.snapshots.u4.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let model = OnboardingModel(runner: FixtureRunner(platform: platform), detector: FakeDetector(result: access), defaults: defaults)
        model.checkAccess()
        if claimed { model.claimGranted() }
        return model
    }
    func cartografo(_ access: DiskAccess, _ data: Analyze? = nil, ago: TimeInterval = 26 * 60) -> CartografoModel {
        let model = CartografoModel(runner: FixtureRunner(platform: platform))
        let store = ResultCache(directory: dirCache, coreVersion: "snapshots")
        if let data {
            store.store(data, screen: .cartografo, path: home, savedAt: Date().addingTimeInterval(-ago))
            store.store(home, screen: .cartografo)
        }
        model.cache = store
        model.onboarding = onboarding(access)
        model.homeDirectory = home
        model.staticRender = true
        model.restoreLast()
        return model
    }
    let size = CGSize(width: 1200, height: 780)

    // Hoja de FDA: primera vez (pedir) y «ya lo di» con la sonda en denegado (reparar).
    let ask = onboarding(.denied)
    ask.go(to: .diskAccess)
    try render(OnboardingSheet(model: ask), size: OnboardingSheet.size, to: "u4-fda-hoja-pedir.png")
    let repair = onboarding(.denied, claimed: true)
    repair.go(to: .diskAccess)
    try render(OnboardingSheet(model: repair), size: OnboardingSheet.size, to: "u4-fda-hoja-reparar.png")
    let helper = onboarding(.granted)
    let report = try Contract.decoder.decode(
        DoctorReport.self,
        from: Data(#"{"summary":{"ok":0,"warn":1,"error":0,"skipped":0},"checks":[{"id":"full_disk_access","status":"warn","detail":null,"hint":null}]}"#.utf8))
    helper.applyHelper(report)
    try render(DiskAccessNotice(model: helper).padding(20).background(Theme.background).preferredColorScheme(.dark), size: CGSize(width: 900, height: 190), to: "u4-fda-aviso-ayudante.png")

    // Cartógrafo con caché y aviso parcial: sin permiso, con permiso concedido y completo/obsoleto.
    let sin = cartografo(.denied)
    try render(screenFrame(.cartografo, CartografoScreen(model: sin)), size: CGSize(width: 1200, height: 1100), to: "u4-cartografo-parcial-sin-permiso.png")
    let con = cartografo(.granted)
    try render(screenFrame(.cartografo, CartografoScreen(model: con)), size: CGSize(width: 1200, height: 1100), to: "u4-cartografo-parcial-con-permiso.png")
    let complete = Analyze(
        path: home, overview: false, scanStatus: .complete, totalBytes: Int(372.1e9), totalFiles: 703_900,
        entries: partial.entries.map { Entry(name: $0.name, path: $0.path, sizeBytes: $0.sizeBytes, isDir: true, scanStatus: .complete, kind: folder) },
        largeFiles: [])
    let fresh = cartografo(.granted, complete, ago: 26 * 60)
    try render(screenFrame(.cartografo, CartografoScreen(model: fresh)), size: size, to: "u4-cartografo-cache-analizado-hace-26-min.png")
    let old = cartografo(.granted, complete, ago: 30 * 3600)
    try render(screenFrame(.cartografo, CartografoScreen(model: old)), size: size, to: "u4-cartografo-cache-obsoleta.png")
}

@MainActor
func snapshots() async throws {
    if CommandLine.arguments.contains("--u4") {
#if DEBUG
        SnapshotMode.isActive = true
        try await u4Snapshots()
        exit(0)
#else
        exit(2)
#endif
    }
    if CommandLine.arguments.contains("--ventana-real") {
#if DEBUG
        try await realWindowSnapshots()
        exit(0)
#else
        exit(2)
#endif
    }
    if CommandLine.arguments.contains("--agentes") {
#if DEBUG
        SnapshotMode.isActive = true
        try await agentesSnapshots()
        exit(0)
#else
        exit(2)
#endif
    }
    if CommandLine.arguments.contains("--mayordomo") {
#if DEBUG
        try await mayordomoSnapshots()
        exit(0)
#else
        exit(2)
#endif
    }
    if let icon = argument("--icon") {
        // 1024 × 1024 a escala 1: es el PNG del que sale el `.icns` (3.2).
        try render(AppIconView(), size: CGSize(width: 1024, height: 1024), scale: 1, to: URL(fileURLWithPath: icon).lastPathComponent)
        return
    }
#if DEBUG
    let models = ScreenModels(runner: FixtureRunner(platform: platform))
    SnapshotMode.isActive = true
    // `ImageRenderer` no ejecuta `.task`: las pantallas de lectura se cargan antes de dibujar.
    await models.home.refresh()
    for _ in 0..<8 { await models.medico.refresh() }
    await models.diagnostico.refresh()
    for route in Route.allCases {
        try render(ShellFrame(route: route, models: models), size: CGSize(width: 1200, height: 780), to: "\(route.rawValue).png")
    }
    // Médico y Diagnóstico desplazan en la app; aquí se dibujan enteros en una ventana más alta.
    for (route, height) in [(Route.medico, 1300.0), (.diagnostico, 1560.0)] {
        try render(ShellFrame(route: route, models: models), size: CGSize(width: 1200, height: height), to: "\(route.rawValue)-completo.png")
    }
    // Inicio con detector falso: el banner del Acceso Completo al Disco no depende de este Mac.
    for access in [DiskAccess.granted, .denied] {
        let onboarding = OnboardingModel(
            runner: FixtureRunner(platform: platform), detector: FakeDetector(result: access),
            defaults: UserDefaults(suiteName: "io.github.pablichoka.crewdeck.snapshots")!)
        onboarding.checkAccess()
        let home = HomeModel(runner: FixtureRunner(platform: platform), onboarding: onboarding)
        await home.refresh()
        let frame = HStack(spacing: 0) {
            Sidebar(selection: .constant(.home))
            Rectangle().fill(Theme.border).frame(width: 1)
            HomeScreen(model: home)
        }
        .background(Theme.background)
        try render(frame, size: CGSize(width: 1200, height: 780), to: "home-\(access == .granted ? "con" : "sin")-acceso.png")
    }
    try render(gallery(), size: CGSize(width: 900, height: 640), to: "componentes.png")
    // Barra indeterminada congelada en varias fases (U3): entra por la izquierda, cruza, sale del todo y reentra.
    let phases: [(Double, String)] = [(0, "t=0 (fuera, izquierda)"), (0.1, "entrando"), (0.3, "tramo 1/3"), (0.45, "centro"), (0.6, "tramo 2/3"), (0.8, "saliendo"), (0.9, "fuera, derecha"), (0.97, "pista vacía")]
    try render(
        VStack(alignment: .leading, spacing: 14) {
            ForEach(phases, id: \.0) { phase, label in
                HStack(spacing: 14) {
                    Text(label).font(Typography.mono(11)).foregroundStyle(Theme.muted).frame(width: 170, alignment: .leading)
                    IndeterminateBar(accent: Theme.amber, frozenPhase: phase)
                }
            }
        }
        .padding(24).background(Theme.background).preferredColorScheme(.dark),
        size: CGSize(width: 700, height: 300), to: "barra-fases.png")
    try await onboardingSnapshots()
    try await actionSnapshots()
    try render(AppIconView(), size: CGSize(width: 1024, height: 1024), scale: 0.5, to: "icono.png")
#else
    FileHandle.standardError.write(Data("las capturas de pantallas solo existen en un build debug; en release solo --icon\n".utf8))
    exit(2)
#endif
}

do {
    try await snapshots()
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
