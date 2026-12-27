import CrewdeckKit
import Foundation
import Observation

/// Modelo de `MayordomoScreen` (`software`, 3.7). En macOS es solo lectura.
@Observable @MainActor
public final class MayordomoModel {
    public enum Sort: Equatable { case size, name }
    public enum Phase: Equatable { case idle, loading, loaded }

    /// Fila de la lista. `key` es único aunque el contrato repita `id` (la misma app en dos carpetas):
    /// con claves repetidas `ForEach` superpone o pierde filas.
    public struct Row: Identifiable, Equatable {
        public let key: String
        public let item: SoftwareItem
        public var id: String { key }
    }

    public let runner: any CrewdeckRunning
    /// Caché de disco y su caducidad (`nil` en pruebas que no la usan).
    @ObservationIgnored public var cache: ResultCache?
    @ObservationIgnored public var ttl = CacheTTL()

    public private(set) var report: SoftwareReport? {
        didSet { recompute() }
    }
    public private(set) var phase: Phase = .idle
    public private(set) var error: Presentacion?
    public private(set) var notice: Presentacion?
    public private(set) var loadedAt: Date?
    /// Inicio de la lectura en curso: el panel de progreso cuenta desde aquí y no desde cada redibujado.
    public private(set) var loadingStartedAt: Date?
    public var sort: Sort = .size {
        didSet { if sort != oldValue { recompute() } }
    }
    public var query = "" {
        didSet { if query != oldValue { recompute() } }
    }
    /// Desinstalar dentro de la app: restos, hoja de confirmación, Papelera y «Deshacer».
    public let uninstall: UninstallFlow
    /// Carpetas donde se buscan los `.app` (las pruebas ponen una temporal).
    @ObservationIgnored public var appRoots = AppCatalog.defaultRoots
    /// `.app` de cada fila (`item.id`), buscado por nombre tras cargar la lista.
    public private(set) var apps: [String: AppRef] = [:]
    /// Ya se buscaron los `.app`: hasta entonces los botones esperan.
    public private(set) var appsIndexed = false
    /// Fila seleccionada (`key`): su panel de detalle sale encima de la lista.
    public var selectedKey: String?
    /// Solo para las capturas: `id` de la fila cuya burbuja se muestra sin ratón.
    public var forcedHoverID: String?
    /// Solo para las capturas: `ImageRenderer` no dibuja `ScrollView` ni `TextField`.
    public var staticRender = false

    /// Filas filtradas por nombre (sin distinguir mayúsculas ni acentos) y ordenadas. Se calculan una vez
    /// por cambio de lista, búsqueda u orden, no en cada redibujado.
    public private(set) var visible: [SoftwareItem] = []
    public private(set) var rows: [Row] = []
    /// Alguna app trae `last_used`: si ninguna lo trae, la pantalla no reserva la columna.
    public private(set) var hasLastUsed = false

    public init(runner: any CrewdeckRunning, uninstall: UninstallFlow? = nil) {
        self.runner = runner
        self.uninstall = uninstall ?? UninstallFlow(runner: runner)
        self.uninstall.onFinished = { [weak self] in await self?.refresh() }
    }

    // MARK: Desinstalar

    /// Qué se puede hacer con una fila.
    public enum Availability: Equatable {
        /// Aún se están buscando los `.app`.
        case checking
        case available(AppRef)
        /// App de Apple u otra que Crewdeck no toca, con el motivo.
        case protected(String)
        /// No se encontró su `.app` en `/Applications` ni en `~/Applications`.
        case notFound
    }

    public func availability(of item: SoftwareItem) -> Availability {
        guard appsIndexed else { return .checking }
        guard let ref = apps[item.id] else { return .notFound }
        if let reason = ref.protectionReason { return .protected(reason) }
        return .available(ref)
    }

    public static let notFoundText =
        "Crewdeck no encontró el .app de esta fila en /Applications ni en ~/Applications, así que no puede desinstalarla."

    public var selectedItem: Row? { rows.first { $0.key == selectedKey } }

    /// Busca el `.app` de cada fila (lectura de carpetas y de `Info.plist`, fuera del hilo principal).
    private func indexApps() async {
        let roots = appRoots
        let items = report?.items ?? []
        let found = await Task.detached { () -> [String: AppRef] in
            let catalog = AppCatalog(roots: roots)
            var map: [String: AppRef] = [:]
            for item in items { if let ref = catalog.resolve(name: item.name) { map[item.id] = ref } }
            return map
        }.value
        apps = found
        appsIndexed = true
    }

    /// «Desinstalar…»: lee los restos y abre la hoja.
    public func startUninstall(_ item: SoftwareItem) async {
        guard case .available(let ref) = availability(of: item) else { return }
        await uninstall.begin(UninstallTarget(name: item.name, source: item.source, app: ref))
    }

    public var total: Int? { report?.totalBytes }

    /// Por tamaño: de mayor a menor y los `null` al final; el nombre desempata.
    private func recompute() {
        let all = report?.items ?? []
        hasLastUsed = all.contains { ($0.lastUsed ?? 0) > 0 }
        let needle = Self.fold(query.trimmingCharacters(in: .whitespaces))
        // El nombre se pliega una sola vez por app (el plegado con locale es lo caro del orden).
        var keyed = all.map { (item: $0, folded: Self.fold($0.name)) }
        if !needle.isEmpty { keyed = keyed.filter { $0.folded.contains(needle) } }
        switch sort {
        case .name:
            keyed.sort { $0.folded < $1.folded }
        case .size:
            keyed.sort { a, b in
                switch (a.item.sizeBytes, b.item.sizeBytes) {
                case (let x?, let y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.folded < b.folded
                }
            }
        }
        visible = keyed.map(\.item)
        var seen: [String: Int] = [:]
        rows = visible.map { item in
            let n = seen[item.id, default: 0]
            seen[item.id] = n + 1
            return Row(key: n == 0 ? item.id : "\(item.id)#\(n)", item: item)
        }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_ES"))
    }

    /// Carga la lista una vez: primero la guardada en disco (sin lanzar nada); si no hay, la lee. `refresh()` la repite.
    public func loadIfNeeded() async {
        guard report == nil else { return }
        if let cached = cache?.load(SoftwareReport.self, screen: .mayordomo) {
            report = cached.value
            loadedAt = cached.savedAt
            await indexApps()
            return
        }
        await refresh()
    }

    private var autoloaded = false

    /// Una vez por sesión: la lista guardada al instante y la de ahora por detrás. No cuelga de la vista.
    public func autoload() async {
        guard !autoloaded else { return }
        autoloaded = true
        await Task {
            let cached = self.report == nil && self.cache?.load(SoftwareReport.self, screen: .mayordomo) != nil
            await self.loadIfNeeded()
            if cached { await self.refresh() }
        }.value
    }

    /// El resultado guardado supera su caducidad: se avisa, no se vuelve a leer solo.
    public var isStale: Bool {
        guard let loadedAt else { return false }
        return ttl.isStale(loadedAt, screen: .mayordomo)
    }

    /// Repite la lectura de la pantalla (⌘R).
    public func refresh() async {
        guard phase != .loading else { return }
        phase = .loading
        loadingStartedAt = Date()
        defer { phase = .loaded }
        do {
            let outcome = try await runner.run(.software, as: SoftwareReport.self)
            report = outcome.data
            loadedAt = Date()
            cache?.store(outcome.data, screen: .mayordomo)
            error = nil
            notice = ErrorPresentation.notice(forReportExitCode: outcome.exitCode)
            if selectedItem == nil { selectedKey = nil }
            await indexApps()
        } catch let bridge as BridgeError {
            error = ErrorPresentation.make(bridge, for: .software)
        } catch {
            self.error = ErrorPresentation.make(.launchFailed("\(error)"), for: .software)
        }
    }

    /// Tamaño de la fila; `size_bytes` nulo (Mole no lo midió) se pinta «--».
    public static func sizeText(_ bytes: Int?) -> String {
        bytes.map(Bytes.format) ?? "--"
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_ES")
        formatter.dateFormat = "d MMM y"
        return formatter
    }()

    /// «Último uso» (`last_used` es época Unix; `null` → no se pinta).
    public static func lastUsedText(_ epoch: Int?) -> String? {
        guard let epoch, epoch > 0 else { return nil }
        return "Último uso: " + dayFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }
}
