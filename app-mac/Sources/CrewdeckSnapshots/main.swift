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
func render<V: View>(_ view: V, size: CGSize, to name: String) throws {
    let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
    renderer.scale = 2
    guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
        let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    else {
        throw CocoaError(.fileWriteUnknown)
    }
    let url = out.appendingPathComponent(name)
    try png.write(to: url)
    print("\(url.path) \(Int(size.width * 2)) x \(Int(size.height * 2))")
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

/// Icono provisional (3.2): «C» de neón verde y cinco puntos con el color de cada ayudante. R11 lo sustituye.
@MainActor
func provisionalIcon() -> some View {
    ZStack {
        RoundedRectangle(cornerRadius: 112).fill(Theme.background)
        Circle()
            .trim(from: 0.14, to: 0.86)
            .stroke(Theme.green, style: StrokeStyle(lineWidth: 44, lineCap: .round))
            .frame(width: 280, height: 280)
            .neonGlow(Theme.green)
            .offset(y: -30)
        HStack(spacing: 22) {
            ForEach([Theme.green, Theme.cyan, Theme.magenta, Theme.amber, Theme.violet], id: \.self) { color in
                Circle().fill(color).frame(width: 30, height: 30).neonGlow(color)
            }
        }
        .offset(y: 150)
    }
    .frame(width: 512, height: 512)
}

MainActor.assumeIsolated {
    do {
        if let icon = argument("--icon") {
            try render(provisionalIcon(), size: CGSize(width: 512, height: 512), to: URL(fileURLWithPath: icon).lastPathComponent)
            exit(0)
        }
        let models = ScreenModels(runner: FixtureRunner(platform: platform))
        for route in Route.allCases {
            try render(ShellFrame(route: route, models: models), size: CGSize(width: 1200, height: 780), to: "\(route.rawValue).png")
        }
        try render(gallery(), size: CGSize(width: 900, height: 640), to: "componentes.png")
    } catch {
        FileHandle.standardError.write(Data("error: \(error)\n".utf8))
        exit(1)
    }
}
