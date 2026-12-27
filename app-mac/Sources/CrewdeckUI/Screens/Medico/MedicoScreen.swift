import AppKit
import CrewdeckKit
import SwiftUI

/// Médico (`status`, verde): superficie de vigilancia. Salud, CPU, memoria y disco arriba, gráfica de las
/// últimas 60 muestras y debajo procesos, batería, GPU, Bluetooth y equipo (3.7).
public struct MedicoScreen: View {
    private let model: MedicoModel

    public init(model: MedicoModel) {
        self.model = model
    }

    private let accent = Route.medico.accent

    public var body: some View {
        Group {
            if let error = model.error, error.style == .fullScreen, model.status == nil {
                fullScreenError(error)
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .task {
            model.setVisible(true)
            model.restoreCached()
            await model.refresh()
            await model.run()
        }
        .onDisappear { model.setVisible(false) }
        .sheet(
            isPresented: Binding(
                get: { model.snapshots.phase == .confirming }, set: { if !$0 { model.snapshots.dismiss() } })
        ) {
            if let summary = model.snapshots.summary {
                ConfirmSheet(
                    summary: summary, accent: accent,
                    onConfirm: {
                        Task {
                            await model.snapshots.confirm()
                            await model.refresh()
                        }
                    }, onCancel: { model.snapshots.dismiss() })
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.setAppActive(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            model.setAppActive(false)
        }
    }

    private func fullScreenError(_ error: Presentacion) -> some View {
        Group {
            if error.linksToDiagnostico {
                MissingMole()
            } else {
                VStack(spacing: 12) {
                    Text(error.title ?? "Error").font(Typography.screenTitle).foregroundStyle(Theme.text)
                    Text(error.message).font(Typography.body).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var content: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let error = model.error {
                    ErrorBanner(error) { Task { await model.refresh() } }
                }
                if let notice = model.snapshots.notice {
                    ErrorBanner(notice, onDismiss: { model.snapshots.clearNotice() })
                }
                if let status = model.status {
                    summaryRow(status)
                    MedicoChart(history: model.history, accent: accent)
                    details(status)
                } else if model.error == nil {
                    Text("Leyendo el estado de tu Mac")
                        .font(Typography.body)
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 40)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(28)
        }
    }

    // MARK: Cabecera

    private var header: some View {
        HStack(spacing: 14) {
            Monigote(id: "medico", accent: accent, size: Monigote.headerSize)
            Text(Route.medico.title).font(Typography.screenTitle).foregroundStyle(Theme.text)
            Spacer()
            if model.isPaused { MedicoChip(text: "EN PAUSA", color: Theme.warning) }
            IconButton(
                title: model.isPaused ? "Reanudar" : "Pausar (se lee cada 10 s)",
                symbol: model.isPaused ? "play.fill" : "pause.fill", accent: accent
            ) { Task { await model.togglePause() } }
            IconButton(title: "Actualizar (⌘R)", symbol: "arrow.clockwise", accent: accent) {
                Task { await model.refresh() }
            }
        }
    }

    // MARK: Fila superior

    private func summaryRow(_ status: Status) -> some View {
        HStack(alignment: .top, spacing: 14) {
            if let score = status.healthScore { healthCard(score, message: status.healthScoreMsg) }
            cpuCard(status.cpu)
            memoryCard(status.memory)
            disksCard(status.disks)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func healthCard(_ score: Int, message: String?) -> some View {
        MedicoCard(title: "SALUD", fill: true) {
            HStack(spacing: 14) {
                MedicoRing(fraction: Double(score) / 100, color: MedicoFormat.healthColor(score), text: "\(score)")
                    .frame(width: 82, height: 82)
                    .tip("Puntuación de salud de Mole, sobre 100")
                if let message {
                    Text(MedicoFormat.spanish(message)).font(Typography.secondary).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    private func cpuCard(_ cpu: Cpu) -> some View {
        MedicoCard(title: "CPU", fill: true) {
            HStack(spacing: 14) {
                MedicoRing(
                    fraction: cpu.usagePercent / 100, color: accent, text: String(Int(cpu.usagePercent.rounded())) + "%"
                )
                .frame(width: 82, height: 82)
                VStack(alignment: .leading, spacing: 8) {
                    Fact(
                        symbol: "cpu", value: "\(cpu.coreCount ?? cpu.logicalCpus)",
                        tip: cpu.coreCount != nil ? "Núcleos" : "CPU lógicas")
                    if let l1 = cpu.load1, let l5 = cpu.load5, let l15 = cpu.load15 {
                        let loads = [l1, l5, l15].map { MedicoFormat.decimal($0, digits: 2) }
                        Fact(
                            symbol: "gauge.with.needle", value: loads[0],
                            tip: "Carga media (1, 5 y 15 min): \(loads.joined(separator: " · "))")
                    }
                }
            }
        }
    }

    private func memoryCard(_ memory: Memory) -> some View {
        let fraction = memory.totalBytes > 0 ? Double(memory.usedBytes) / Double(memory.totalBytes) : 0
        return MedicoCard(title: "MEMORIA", fill: true) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(MedicoFormat.percent(fraction * 100))
                        .font(Typography.mono(18, semibold: true))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    if let pressure = memory.pressure {
                        let chip = MedicoFormat.pressure(pressure)
                        MedicoChip(text: chip.label, color: chip.color).tip("Presión de memoria")
                    }
                }
                MedicoBar(fraction: fraction, color: MedicoFormat.usageColor(fraction))
                Text("\(Bytes.format(memory.usedBytes)) de \(Bytes.format(memory.totalBytes))")
                    .font(Typography.mono(11.5))
                    .foregroundStyle(Theme.muted)
                if let swapUsed = memory.swapUsedBytes, let swapTotal = memory.swapTotalBytes, swapTotal > 0 {
                    Fact(
                        symbol: "arrow.left.arrow.right", value: Bytes.format(swapUsed),
                        tip: "Intercambio en disco: \(Bytes.format(swapUsed)) de \(Bytes.format(swapTotal))")
                }
            }
        }
    }

    private func disksCard(_ disks: [Disk]) -> some View {
        MedicoCard(title: "DISCO", fill: true) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(disks.prefix(3).enumerated()), id: \.offset) { _, disk in
                    let used = disk.totalBytes > 0 ? 1 - Double(disk.freeBytes) / Double(disk.totalBytes) : 0
                    VStack(alignment: .leading, spacing: 8) {
                        // El disco de arranque no necesita nombre; los demás, el de su volumen.
                        if disk.mount != "/" {
                            Fact(
                                symbol: disk.external == true ? "externaldrive" : "internaldrive",
                                value: (disk.mount as NSString).lastPathComponent, tip: disk.mount, color: Theme.text)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Bytes.format(disk.freeBytes))
                                .font(Typography.mono(18, semibold: true))
                                .foregroundStyle(Theme.text)
                            Text("libres").font(Typography.secondary).foregroundStyle(Theme.muted)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        MedicoBar(fraction: used, color: MedicoFormat.usageColor(used))
                        Fact(
                            symbol: "internaldrive", value: Bytes.format(disk.totalBytes), tip: "Capacidad total")
                        if let purgeable = disk.purgeableBytes {
                            Fact(
                                symbol: "arrow.3.trianglepath", value: "+\(Bytes.format(purgeable))",
                                tip: "Purgable: macOS lo libera solo cuando le hace falta. Finder lo cuenta como libre.")
                        }
                        if disk.mount == "/", disk.purgeableBytes != nil {
                            Button(model.snapshots.isBusy ? "Un momento…" : "Limpiar…") {
                                Task {
                                    await model.snapshots.begin()
                                }
                            }
                            .buttonStyle(CrewButtonStyle(accent: accent))
                            .disabled(model.snapshots.isBusy)
                            .tip("Borrar las instantáneas locales de Time Machine")
                        }
                    }
                }
                if disks.isEmpty {
                    Text("Sin discos").font(Typography.secondary).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    // MARK: Detalle

    private func details(_ status: Status) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 14) {
                processes(status.topProcesses)
                if let peripherals = status.peripherals, !peripherals.isEmpty { peripheralList(peripherals) }
                equipment(status)
            }
            VStack(spacing: 14) {
                if let batteries = status.batteries, !batteries.isEmpty { batteryCard(batteries) }
                if !status.gpu.isEmpty { gpuCard(status.gpu) }
                if let bluetooth = status.bluetooth, !bluetooth.isEmpty { bluetoothCard(bluetooth) }
            }
        }
    }

    private func processes(_ list: [TopProcess]) -> some View {
        MedicoCard(title: "PROCESOS") {
            VStack(spacing: 6) {
                ForEach(Array(list.prefix(8).enumerated()), id: \.offset) { _, process in
                    HStack {
                        Text(process.name)
                            .font(Typography.secondary)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(MedicoFormat.percent(process.cpuPercent))
                            .font(Typography.mono(11.5))
                            .foregroundStyle(accent)
                            .frame(width: 88, alignment: .trailing)
                        Text(MedicoFormat.bytes(process.memoryBytes) ?? "")
                            .font(Typography.mono(11.5))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 88, alignment: .trailing)
                    }
                }
                if list.isEmpty {
                    Text("Sin procesos").font(Typography.secondary).foregroundStyle(Theme.muted)
                }
            }
        }
    }

    private func peripheralList(_ list: [Peripheral]) -> some View {
        MedicoCard(title: "PERIFÉRICOS") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, item in
                    HStack {
                        Text(item.name).font(Typography.secondary).foregroundStyle(Theme.text)
                        Spacer()
                        if let percent = item.percent {
                            Text(MedicoFormat.percent(percent)).font(Typography.mono(11.5)).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
        }
    }

    private func batteryCard(_ batteries: [Battery]) -> some View {
        MedicoCard(title: "BATERÍA") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(batteries.enumerated()), id: \.offset) { _, battery in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(MedicoFormat.percent(battery.percent))
                                .font(Typography.mono(14, semibold: true))
                                .foregroundStyle(Theme.text)
                            if let state = battery.status {
                                Text(MedicoFormat.spanish(state)).font(Typography.secondary).foregroundStyle(Theme.muted)
                            }
                        }
                        MedicoBar(fraction: battery.percent / 100, color: accent)
                        HStack(spacing: 18) {
                            if let health = battery.health {
                                Fact(symbol: "heart", value: MedicoFormat.spanish(health), tip: "Salud de la batería")
                            }
                            if let cycles = battery.cycleCount {
                                Fact(symbol: "arrow.triangle.2.circlepath", value: "\(cycles)", tip: "Ciclos de carga")
                            }
                            if let capacity = battery.capacityPercent {
                                Fact(symbol: "battery.100", value: "\(capacity) %", tip: "Capacidad respecto a la de fábrica")
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    private func gpuCard(_ gpus: [Gpu]) -> some View {
        MedicoCard(title: "GPU") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(gpus.enumerated()), id: \.offset) { _, gpu in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(MedicoFormat.spanish(gpu.name)).font(Typography.secondary).foregroundStyle(Theme.text)
                        // Con `note`, el uso es el marcador de Mole y no una medida.
                        if gpu.note == nil || gpu.note?.hasPrefix("sppci_") == true, let usage = gpu.usagePercent {
                            Text(MedicoFormat.percent(usage)).font(Typography.mono(11.5)).foregroundStyle(Theme.muted)
                        }
                        if let note = gpu.note, !note.hasPrefix("sppci_") {
                            Text(MedicoFormat.spanish(note)).font(Typography.mono(11)).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
        }
    }

    private func bluetoothCard(_ list: [Bluetooth]) -> some View {
        MedicoCard(title: "BLUETOOTH") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, device in
                    HStack {
                        Text(MedicoFormat.spanish(device.name)).font(Typography.secondary).foregroundStyle(Theme.text)
                        Spacer()
                        if let battery = device.battery {
                            Text(battery).font(Typography.mono(11.5)).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
        }
    }

    private func equipment(_ status: Status) -> some View {
        MedicoCard(title: "EQUIPO") {
            VStack(spacing: 6) {
                ForEach(Array(status.equipmentRows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.name).font(Typography.secondary).foregroundStyle(Theme.muted)
                        Spacer(minLength: 12)
                        Text(row.value)
                            .font(Typography.mono(11.5))
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        }
    }
}

// MARK: - Piezas

/// Tarjeta de superficie con título en mono.
struct MedicoCard<Content: View>: View {
    let title: String
    /// Ocupa todo el alto disponible (las cuatro tarjetas de la fila superior salen iguales).
    var fill = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Typography.label).tracking(0.8).foregroundStyle(Theme.muted)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// Anillo con una cifra en el centro.
struct MedicoRing: View {
    let fraction: Double
    let color: Color
    let text: String

    var body: some View {
        ZStack {
            Circle().stroke(Theme.border, lineWidth: 8)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .neonGlow(color)
            Text(text).font(Typography.mono(17, semibold: true)).foregroundStyle(Theme.text)
        }
    }
}

/// Barra de proporción.
struct MedicoBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surface2)
                Capsule().fill(color).frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 6)
    }
}

struct MedicoChip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(Typography.mono(10.5, semibold: true))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.6), lineWidth: 1))
            .background(color.opacity(0.1))
    }
}

/// Gráfica de CPU y memoria de las últimas 60 muestras (más reciente a la derecha).
struct MedicoChart: View {
    let history: [MedicoModel.Sample]
    let accent: Color

    var body: some View {
        MedicoCard(title: "CPU Y MEMORIA") {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { proxy in
                    ZStack {
                        ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { level in
                            Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 1)
                                .position(x: proxy.size.width / 2, y: proxy.size.height * level)
                        }
                        line(\.cpu, color: accent, in: proxy.size)
                        line(\.memory, color: Theme.info, in: proxy.size)
                    }
                }
                .frame(height: 110)
                HStack(spacing: 18) {
                    legend("CPU", color: accent, value: history.last?.cpu)
                    legend("Memoria", color: Theme.info, value: history.last?.memory)
                    Spacer()
                }
            }
        }
    }

    private func points(_ value: KeyPath<MedicoModel.Sample, Double>, in size: CGSize) -> [CGPoint] {
        let step = size.width / CGFloat(MedicoModel.historyLimit - 1)
        let count = history.count
        return history.enumerated().map { index, sample in
            let x = size.width - CGFloat(count - 1 - index) * step
            let y = size.height * (1 - CGFloat(min(max(sample[keyPath: value], 0), 100) / 100))
            return CGPoint(x: x, y: y)
        }
    }

    private func line(_ value: KeyPath<MedicoModel.Sample, Double>, color: Color, in size: CGSize) -> some View {
        let pts = points(value, in: size)
        return ZStack {
            Path { path in
                guard let first = pts.first else { return }
                path.move(to: first)
                pts.dropFirst().forEach { path.addLine(to: $0) }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let last = pts.last {
                Circle().fill(color).frame(width: 7, height: 7).position(last)
            }
        }
        .neonGlow(color)
    }

    private func legend(_ name: String, color: Color, value: Double?) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).font(Typography.secondary).foregroundStyle(Theme.muted)
            if let value {
                Text(MedicoFormat.percent(value)).font(Typography.mono(11.5)).foregroundStyle(Theme.text)
            }
        }
    }
}
