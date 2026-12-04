import CrewdeckKit
import SwiftUI

/// Hoja de primer arranque (3.11): qué es Crewdeck, Acceso Completo al Disco y Mole.
public struct OnboardingSheet: View {
    private let model: OnboardingModel
    @Environment(\.dismiss) private var dismiss

    public init(model: OnboardingModel) {
        self.model = model
    }

    public static let size = CGSize(width: 580, height: 460)

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Group {
                switch model.step {
                case .about: about
                case .diskAccess: diskAccess
                case .mole: mole
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 20)
            footer
        }
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .task { model.checkAccess() }
        .task(id: model.step) {
            if model.step == .mole { await model.loadMole() }
        }
    }

    // MARK: Cabecera y pie

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(OnboardingModel.Step.allCases, id: \.rawValue) { step in
                    Capsule()
                        .fill(step.rawValue <= model.step.rawValue ? Theme.green : Theme.border)
                        .frame(width: 36, height: 4)
                }
                Spacer()
                Text("Paso \(model.step.rawValue + 1) de \(OnboardingModel.Step.allCases.count)")
                    .font(Typography.mono(11))
                    .foregroundStyle(Theme.muted)
            }
            Text(model.step.title)
                .font(Typography.screenTitle)
                .foregroundStyle(Theme.text)
        }
    }

    private var footer: some View {
        HStack {
            if !model.isFirstStep {
                Button("Atrás") { model.back() }.buttonStyle(CrewButtonStyle(accent: Theme.muted))
            }
            Spacer()
            switch model.step {
            case .about:
                Button("Siguiente") { model.next() }.buttonStyle(CrewButtonStyle())
            case .diskAccess:
                Button(model.access == .granted ? "Siguiente" : "Seguir sin acceso") { model.next() }
                    .buttonStyle(CrewButtonStyle())
            case .mole:
                Button("Empezar") {
                    model.finish()
                    dismiss()
                }
                .buttonStyle(CrewButtonStyle())
            }
        }
    }

    // MARK: Paso 1

    private var about: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Cinco ayudantes que cuidan tu Mac con Mole por debajo.")
                .font(Typography.ui(16))
                .foregroundStyle(Theme.text)
            HStack(spacing: 14) {
                ForEach(Route.helpers) { route in
                    VStack(spacing: 6) {
                        if let figure = Monigote(route: route, size: 52) { figure }
                        Text(route.title)
                            .font(Typography.mono(11))
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
            bullet("Nada se borra sin una vista previa y tu confirmación.")
            bullet("Mayordomo desinstala apps con sus restos: todo va a la Papelera y se puede deshacer. Hace falta el Acceso total al disco.")
            bullet("Crewdeck nunca usa sudo: lo que pide permisos de administrador se omite y se avisa.")
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(Theme.green).frame(width: 6, height: 6).padding(.top, 7)
            Text(text).font(Typography.body).foregroundStyle(Theme.muted)
        }
    }

    // MARK: Paso 2

    private var diskAccess: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(
                "Mole lee cachés y carpetas protegidas de ~/Library. Sin este acceso, el análisis y la limpieza se quedan cortos."
            )
            .font(Typography.body)
            .foregroundStyle(Theme.muted)
            accessStatus
            Text(
                DiskAccessText.steps(model.advice == .none ? .ask : model.advice)
                    ?? "En Ajustes del Sistema, Privacidad y seguridad, Acceso completo al disco: activa Crewdeck o añádelo con +."
            )
            .font(Typography.secondary)
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Abrir Ajustes") { model.openSettings() }.buttonStyle(CrewButtonStyle())
                if model.access != .granted && model.advice != .repair {
                    Button("Ya lo he dado") { model.claimGranted() }.buttonStyle(CrewButtonStyle(accent: Theme.muted))
                }
                Button("Comprobar de nuevo") { model.checkAccess() }.buttonStyle(CrewButtonStyle(accent: Theme.muted))
            }
        }
    }

    @ViewBuilder private var accessStatus: some View {
        let (text, color, symbol): (String, Color, String) =
            switch model.access {
            case .granted: ("Acceso concedido", Theme.ok, "checkmark.circle")
            case .denied: ("Sin acceso todavía", Theme.warning, "exclamationmark.triangle")
            case .unknown: ("No se pudo comprobar", Theme.muted, "questionmark.circle")
            case nil: ("Comprobando", Theme.muted, "ellipsis.circle")
            }
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).font(Typography.ui(14, semibold: true)).foregroundStyle(color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(color.opacity(0.6), lineWidth: 1))
    }

    // MARK: Paso 3

    @ViewBuilder private var mole: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let installed = model.core?.installed {
                Text("Mole \(installed.moleVersion) está instalado.")
                    .font(Typography.ui(16, semibold: true))
                    .foregroundStyle(Theme.ok)
                detail("Versión del paquete", installed.version)
                detail("Firma", installed.signature == "verified" ? "verificada" : "sin firmar")
            } else if let error = model.coreError {
                ErrorBanner(error) { Task { await model.loadMole() } }
            } else if model.core != nil {
                Text("Mole todavía no está instalado. Instálalo desde la Terminal con:")
                    .font(Typography.body)
                    .foregroundStyle(Theme.muted)
                Text(model.installCommand)
                    .font(Typography.mono(13))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Button("Comprobar de nuevo") { Task { await model.loadMole() } }
                    .buttonStyle(CrewButtonStyle(accent: Theme.muted))
            } else {
                Text("Comprobando Mole")
                    .font(Typography.body)
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    private func detail(_ name: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(name).font(Typography.secondary).foregroundStyle(Theme.muted)
            Text(value).font(Typography.mono(12.5)).foregroundStyle(Theme.text)
        }
    }
}
