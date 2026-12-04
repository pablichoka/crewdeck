import CrewdeckKit
import SwiftUI

/// Agentes (naranja): cómo conectar Claude, Hermes u otro agente a `crewdeck mcp`, el interruptor de
/// `allow_apply`, el registro de auditoría y «Probar conexión». Sin servidor en segundo plano.
public struct AgentesScreen: View {
    @Bindable private var model: AgentesModel
    private let accent = Route.agentes.accent

    public init(model: AgentesModel) {
        self.model = model
    }

    public var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusCard
                probeCard
                if model.binary != nil {
                    ForEach(McpSnippets.Client.allCases) { snippetCard($0) }
                }
                permissionCard
                auditCard
            }
            .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .task { await model.refresh() }
    }

    // MARK: Cabecera y estado

    private var header: some View {
        HStack(spacing: 14) {
            Monigote(id: "agentes", accent: accent, size: Monigote.headerSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(Route.agentes.title).font(Typography.screenTitle).foregroundStyle(Theme.text)
                Text(Route.agentes.summary).font(Typography.secondary).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button("Volver a comprobar") { Task { await model.refresh() } }
                .buttonStyle(CrewButtonStyle(accent: accent))
        }
    }

    private var statusCard: some View {
        MedicoCard(title: "SERVIDOR MCP") {
            VStack(alignment: .leading, spacing: 8) {
                if let path = model.binaryPath {
                    HStack(spacing: 10) {
                        MedicoChip(text: "DISPONIBLE", color: Theme.ok)
                        Text("crewdeck mcp").font(Typography.mono(12, semibold: true)).foregroundStyle(Theme.text)
                    }
                    Text(path).font(Typography.mono(12)).foregroundStyle(Theme.text).textSelection(.enabled)
                    Text(contractLine).font(Typography.secondary).foregroundStyle(Theme.muted)
                } else {
                    MedicoChip(text: "NO ENCONTRADO", color: Theme.danger)
                    Text("No hay ningún `crewdeck` que lanzar. Se buscó en:")
                        .font(Typography.body).foregroundStyle(Theme.text)
                    ForEach(model.searched, id: \.self) { path in
                        Text(path).font(Typography.mono(12)).foregroundStyle(Theme.muted).textSelection(.enabled)
                    }
                    Text("Instala crewdeck (install.sh) o usa la app empaquetada con build-app.sh.")
                        .font(Typography.secondary).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    private var contractLine: String {
        if case .done(let result) = model.probeState, let version = result.schemaVersion {
            return "Contrato MCP v\(version) (crewdeck \(result.serverVersion), protocolo \(result.protocolVersion))."
        }
        return "Contrato MCP v\(McpSnippets.expectedSchemaVersion) esperado por la app; se confirma al probar la conexión."
    }

    // MARK: Bloques para copiar

    private func snippetCard(_ client: McpSnippets.Client) -> some View {
        let copied = model.copied == client
        return MedicoCard(title: "CONECTAR \(client.title.uppercased())") {
            VStack(alignment: .leading, spacing: 10) {
                Text(client.destination).font(Typography.secondary).foregroundStyle(Theme.muted)
                Text(model.snippet(for: client) ?? "")
                    .font(Typography.mono(12))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                HStack(spacing: 10) {
                    Button(copied ? "Copiado ✓" : "Copiar") { model.copy(client) }
                        .buttonStyle(CrewButtonStyle(accent: copied ? Theme.ok : accent))
                    if copied {
                        Text("En el portapapeles").font(Typography.secondary).foregroundStyle(Theme.ok)
                    }
                }
            }
        }
    }

    // MARK: allow_apply

    private var permissionCard: some View {
        MedicoCard(title: "PERMISOS") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    PixelSwitch(isOn: model.allowApply || model.confirmingEnable, accent: Theme.danger) {
                        model.setAllowApply(!(model.allowApply || model.confirmingEnable))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Permitir que los agentes apliquen limpiezas")
                            .font(Typography.ui(15, semibold: true)).foregroundStyle(Theme.text)
                        Text(
                            "Desactivado por defecto: los agentes solo leen. Activado, pueden ejecutar Barrendero y Mecánico de verdad (`allow_apply` en config.toml)."
                        )
                        .font(Typography.secondary).foregroundStyle(Theme.muted)
                    }
                }
                if let error = model.configError {
                    ErrorBanner(Presentacion(style: .banner, severity: .danger, message: error))
                }
                if model.confirmingEnable {
                    confirmation
                } else if model.allowApply {
                    warning
                }
            }
        }
    }

    private var warning: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ACTIVADO").font(Typography.label).tracking(0.8).foregroundStyle(Theme.danger)
            Text(Self.riskText).font(Typography.secondary).foregroundStyle(Theme.text)
            Text("Los agentes ya conectados deben reiniciar el servidor para verlo.")
                .font(Typography.secondary).foregroundStyle(Theme.muted)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.danger.opacity(0.1))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.danger.opacity(0.6), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("¿ACTIVAR?").font(Typography.label).tracking(0.8).foregroundStyle(Theme.danger)
            Text(Self.riskText).font(Typography.body).foregroundStyle(Theme.text)
            HStack(spacing: 10) {
                Button("Activar") { model.confirmEnable() }
                    .buttonStyle(CrewButtonStyle(accent: Theme.danger, destructive: true))
                Button("Cancelar") { model.cancelEnable() }
                    .buttonStyle(CrewButtonStyle(accent: Theme.muted))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.danger.opacity(0.1))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.danger, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    static let riskText =
        "Un agente podrá borrar cachés y restos, y aplicar ajustes, sin que Crewdeck te pregunte. El texto «APLICAR» que piden las herramientas solo frena errores, no a un agente malicioso. Activa esto solo si tu cliente (Claude, Hermes) te pide permiso en cada llamada destructiva."

    // MARK: Auditoría

    private var auditCard: some View {
        MedicoCard(title: "REGISTRO DE AUDITORÍA · ÚLTIMAS \(AgentesModel.auditLimit)") {
            if model.audit.isEmpty {
                Text("Sin actividad: ningún agente ha intentado aplicar nada.")
                    .font(Typography.secondary).foregroundStyle(Theme.muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.audit.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                        auditRow(entry)
                    }
                }
            }
        }
    }

    private func auditRow(_ entry: McpAuditEntry) -> some View {
        let color = Self.color(event: entry.event)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(Self.timeFormat.string(from: entry.date))
                .font(Typography.mono(12)).foregroundStyle(Theme.muted).frame(width: 118, alignment: .leading)
            MedicoChip(text: entry.event.uppercased(), color: color).frame(width: 96, alignment: .leading)
            Text(entry.tool).font(Typography.mono(12, semibold: true)).foregroundStyle(Theme.text)
            Text(entry.summary).font(Typography.secondary).foregroundStyle(Theme.muted).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    static func color(event: String) -> Color {
        switch event {
        case "rejected": return Theme.warning
        case "started": return Theme.info
        case "finished": return Theme.ok
        default: return Theme.muted
        }
    }

    private static let timeFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "dd/MM HH:mm:ss"
        return formatter
    }()

    // MARK: Probar conexión

    private var probeCard: some View {
        MedicoCard(title: "PROBAR CONEXIÓN") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Button(model.isProbing ? "Probando…" : "Probar conexión") { Task { await model.probe() } }
                        .buttonStyle(CrewButtonStyle(accent: accent))
                        .disabled(model.isProbing || model.binary == nil)
                        .opacity(model.isProbing || model.binary == nil ? 0.45 : 1)
                    Text("Lanza `crewdeck mcp`, pide `initialize` y `tools/list` y lo cierra. No ejecuta ninguna herramienta.")
                        .font(Typography.secondary).foregroundStyle(Theme.muted)
                }
                switch model.probeState {
                case .idle:
                    EmptyView()
                case .running:
                    IndeterminateBar(accent: accent)
                case .failed(let message):
                    ErrorBanner(Presentacion(style: .banner, severity: .danger, message: message, canRetry: false))
                case .done(let result):
                    Text(model.verdict(for: result))
                        .font(Typography.ui(15, semibold: true)).foregroundStyle(Theme.ok)
                    VStack(spacing: 0) {
                        ForEach(Array(result.tools.enumerated()), id: \.element.id) { index, tool in
                            if index > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                            toolRow(tool)
                        }
                    }
                }
            }
        }
    }

    private func toolRow(_ tool: McpToolInfo) -> some View {
        HStack(spacing: 12) {
            MedicoChip(
                text: tool.destructive ? "DESTRUCTIVA" : "SOLO LECTURA",
                color: tool.destructive ? Theme.danger : Theme.ok
            )
            .frame(width: 118, alignment: .leading)
            Text(tool.name).font(Typography.mono(12, semibold: true)).foregroundStyle(Theme.text)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
    }
}

/// Interruptor dibujado en SwiftUI puro (`Toggle` es de AppKit y no sale en las capturas).
struct PixelSwitch: View {
    let isOn: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(isOn ? accent.opacity(0.25) : Theme.surface2)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(isOn ? accent : Theme.muted, lineWidth: 1))
                Rectangle()
                    .fill(isOn ? accent : Theme.muted)
                    .frame(width: 18, height: 18)
                    .padding(3)
            }
            .frame(width: 48, height: 26)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Permitir que los agentes apliquen limpiezas")
        .accessibilityValue(isOn ? "Activado" : "Desactivado")
        .accessibilityAddTraits(.isButton)
    }
}
