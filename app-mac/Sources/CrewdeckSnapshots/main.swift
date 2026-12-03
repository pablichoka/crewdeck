import AppKit
import CrewdeckKit
import CrewdeckUI
import SwiftUI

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

@MainActor
func snapshots() async throws {
    if let icon = argument("--icon") {
        // 1024 × 1024 a escala 1: es el PNG del que sale el `.icns` (3.2).
        try render(AppIconView(), size: CGSize(width: 1024, height: 1024), scale: 1, to: URL(fileURLWithPath: icon).lastPathComponent)
        return
    }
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
    try await onboardingSnapshots()
    try render(AppIconView(), size: CGSize(width: 1024, height: 1024), scale: 0.5, to: "icono.png")
}

do {
    try await snapshots()
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
