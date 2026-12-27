//! Contrato JSON v1 (contracts/v1.md). Todo campo que una fuente puede omitir es `Option`
//! y sale como `null`; nada se inventa.

use serde::{Deserialize, Serialize};

pub const SCHEMA_VERSION: u32 = 1;

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Os {
    Macos,
    Linux,
}

impl Os {
    pub fn current() -> Option<Os> {
        if cfg!(target_os = "macos") {
            Some(Os::Macos)
        } else if cfg!(target_os = "linux") {
            Some(Os::Linux)
        } else {
            None
        }
    }
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum BackendKind {
    Mole,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum ScanStatus {
    Complete,
    Partial,
    Unavailable,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Mode {
    Preview,
    Applied,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum ItemStatus {
    Pending,
    Done,
    Skipped,
    Failed,
}

// ---------------------------------------------------------------------------------------------
// Envoltorio común

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct ErrorBody {
    pub kind: String,
    pub message: String,
}

/// `kind` es el nombre del comando (`status`, `core_status`, `doctor`…) o `error`.
/// `os` y `backend` solo los llevan los cinco comandos del backend.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Envelope<T> {
    pub schema_version: u32,
    pub kind: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub os: Option<Os>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub backend: Option<BackendKind>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub data: Option<T>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<ErrorBody>,
}

impl<T> Envelope<T> {
    pub fn ok(kind: &str, data: T) -> Self {
        Envelope {
            schema_version: SCHEMA_VERSION,
            kind: kind.to_string(),
            os: None,
            backend: None,
            data: Some(data),
            error: None,
        }
    }

    pub fn with_backend(mut self, os: Option<Os>, backend: BackendKind) -> Self {
        self.os = os;
        self.backend = Some(backend);
        self
    }
}

impl Envelope<()> {
    pub fn failure(error: ErrorBody) -> Self {
        Envelope {
            schema_version: SCHEMA_VERSION,
            kind: "error".to_string(),
            os: None,
            backend: None,
            data: None,
            error: Some(error),
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Clasificación de ficheros (la calcula el CLI, no Mole)

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Kind {
    pub category: String,
    pub label: Option<String>,
    pub extension: Option<String>,
}

// ---------------------------------------------------------------------------------------------
// status

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Status {
    pub host: String,
    pub platform: Option<String>,
    pub collected_at: Option<String>,
    pub uptime_seconds: u64,
    pub procs: Option<u64>,
    pub hardware: Hardware,
    pub health_score: Option<u8>,
    pub health_score_msg: Option<String>,
    pub cpu: Cpu,
    pub gpu: Vec<Gpu>,
    pub memory: Memory,
    pub disks: Vec<Disk>,
    pub temperature_c: Option<f64>,
    pub batteries: Option<Vec<Battery>>,
    pub top_processes: Vec<Process>,
    /// Solo Linux.
    pub peripherals: Option<Vec<Peripheral>>,
    /// Solo Linux.
    pub top_apps: Option<Vec<TopApp>>,
    /// Solo Linux (puede faltar también ahí).
    pub restart_reason: Option<String>,
    /// Solo macOS.
    pub bluetooth: Option<Vec<Bluetooth>>,
}

/// Todos los campos pueden venir vacíos en Mole; `""` se mapea a `None`.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Hardware {
    pub model: Option<String>,
    pub cpu_model: Option<String>,
    pub total_ram: Option<String>,
    pub disk_size: Option<String>,
    pub os_version: Option<String>,
    /// Solo macOS.
    pub refresh_rate: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Cpu {
    pub usage_percent: f64,
    pub logical_cpus: u32,
    pub core_count: Option<u32>,
    pub load1: Option<f64>,
    pub load5: Option<f64>,
    pub load15: Option<f64>,
    /// Solo Linux.
    pub freq_avg_mhz: Option<f64>,
    /// Solo Linux.
    pub freq_max_mhz: Option<f64>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Gpu {
    pub name: String,
    pub usage_percent: Option<f64>,
    pub core_count: Option<u32>,
    pub note: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Memory {
    pub total_bytes: u64,
    pub used_bytes: u64,
    pub available_bytes: Option<u64>,
    pub swap_total_bytes: Option<u64>,
    pub swap_used_bytes: Option<u64>,
    pub pressure: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Disk {
    pub mount: String,
    pub device: Option<String>,
    pub total_bytes: u64,
    /// Libre ahora mismo (`statfs`), sin contar lo purgable.
    pub free_bytes: u64,
    /// Lo que macOS contaría además como disponible (Finder) y liberaría solo si le hace falta.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub purgeable_bytes: Option<u64>,
    pub fstype: Option<String>,
    pub external: Option<bool>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Battery {
    pub percent: f64,
    pub status: Option<String>,
    pub time_left: Option<String>,
    pub health: Option<String>,
    pub cycle_count: Option<u32>,
    pub capacity_percent: Option<u32>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Process {
    pub pid: u32,
    pub name: String,
    pub cpu_percent: f64,
    pub memory_bytes: Option<u64>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Peripheral {
    pub name: String,
    /// `None` cuando el dispositivo solo informa un nivel (Mole da -1).
    pub percent: Option<f64>,
    pub level: Option<String>,
    pub status: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct TopApp {
    pub name: String,
    pub id: Option<String>,
    pub kind: String,
    pub pid: Option<u32>,
    pub processes: u32,
    pub cpu_percent: f64,
    pub memory_bytes: Option<u64>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Bluetooth {
    pub name: String,
    pub connected: bool,
    pub battery: Option<String>,
}

// ---------------------------------------------------------------------------------------------
// analyze

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Analyze {
    pub path: String,
    pub overview: bool,
    pub scan_status: ScanStatus,
    pub total_bytes: u64,
    /// `null` en la vista general (Mole no la calcula).
    pub total_files: Option<u64>,
    pub entries: Vec<Entry>,
    /// `null` en la vista general.
    pub large_files: Option<Vec<LargeFile>>,
    /// Carpetas que no se pudieron abrir (vacía si el análisis es completo). La calcula Crewdeck.
    #[serde(default)]
    pub unread: Vec<Unread>,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum UnreadReason {
    /// EPERM: macOS la protege (Acceso Completo al Disco).
    Permission,
    /// No existe (enlace roto, carpeta borrada durante el análisis).
    Missing,
    /// Permisos POSIX de otro usuario.
    OtherUser,
    /// Cualquier otro error, o la búsqueda se cortó.
    Error,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Unread {
    pub path: String,
    pub reason: UnreadReason,
    pub detail: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Entry {
    pub name: String,
    pub path: String,
    pub size_bytes: u64,
    pub is_dir: bool,
    pub scan_status: ScanStatus,
    pub kind: Kind,
    pub insight: Option<bool>,
    pub cleanable: Option<bool>,
    pub mounted: Option<bool>,
    pub last_access: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct LargeFile {
    pub name: String,
    pub path: String,
    pub size_bytes: u64,
    pub kind: Kind,
}

// ---------------------------------------------------------------------------------------------
// clean | optimize (emisor JSON del fork: D-05, fase B) y software

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
#[serde(try_from = "ActionReportRaw")]
pub struct ActionReport {
    // Privados: `needs_privileges` sale de `items` (`new`) y no puede quedar incoherente.
    mode: Mode,
    needs_privileges: bool,
    items: Vec<ActionItem>,
    total_bytes: Option<u64>,
}

/// Forma de cable de `ActionReport`; `TryFrom` rechaza un `needs_privileges` que no sale de `items`.
#[derive(Deserialize)]
struct ActionReportRaw {
    mode: Mode,
    needs_privileges: bool,
    items: Vec<ActionItem>,
    total_bytes: Option<u64>,
}

impl TryFrom<ActionReportRaw> for ActionReport {
    type Error = String;

    fn try_from(r: ActionReportRaw) -> Result<Self, String> {
        let report = ActionReport::new(r.mode, r.items, r.total_bytes);
        if report.needs_privileges == r.needs_privileges {
            Ok(report)
        } else {
            Err(format!(
                "needs_privileges = {} no coincide con `items`",
                r.needs_privileges
            ))
        }
    }
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct ActionItem {
    pub id: String,
    pub label: String,
    pub bytes: Option<u64>,
    pub count: Option<u64>,
    pub needs_privileges: bool,
    pub status: ItemStatus,
    pub detail: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
#[serde(try_from = "SoftwareReportRaw")]
pub struct SoftwareReport {
    // Privados por lo mismo que en `ActionReport`.
    mode: Mode,
    needs_privileges: bool,
    items: Vec<SoftwareItem>,
    total_bytes: Option<u64>,
}

#[derive(Deserialize)]
struct SoftwareReportRaw {
    mode: Mode,
    needs_privileges: bool,
    items: Vec<SoftwareItem>,
    total_bytes: Option<u64>,
}

impl TryFrom<SoftwareReportRaw> for SoftwareReport {
    type Error = String;

    fn try_from(r: SoftwareReportRaw) -> Result<Self, String> {
        let report = SoftwareReport::new(r.mode, r.items, r.total_bytes);
        if report.needs_privileges == r.needs_privileges {
            Ok(report)
        } else {
            Err(format!(
                "needs_privileges = {} no coincide con `items`",
                r.needs_privileges
            ))
        }
    }
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct SoftwareItem {
    /// `app:<uninstall_name>` en los dos SO.
    pub id: String,
    pub name: String,
    pub source: String,
    pub size_bytes: Option<u64>,
    pub last_used: Option<i64>,
    /// `null` cuando la fuente no lo permite deducir.
    pub needs_privileges: Option<bool>,
    pub status: ItemStatus,
    pub detail: Option<String>,
}

/// `detail` de un paso omitido por pedir root (C-08).
pub const DETAIL_NEEDS_PRIVILEGES: &str = "needs_privileges";

/// Código 3 solo si se pidió algo y nada se pudo hacer por privilegios; si no, 0.
fn privileges_exit_code<'a>(
    mode: Mode,
    mut items: impl ExactSizeIterator<Item = (ItemStatus, &'a Option<String>)>,
) -> i32 {
    let blocked = mode == Mode::Applied
        && items.len() > 0
        && items.all(|(s, d)| {
            s == ItemStatus::Skipped && d.as_deref() == Some(DETAIL_NEEDS_PRIVILEGES)
        });
    if blocked {
        3
    } else {
        0
    }
}

impl ActionReport {
    /// `needs_privileges` sale de `items` (v1.md §5.3): algún elemento lo pide.
    pub fn new(mode: Mode, items: Vec<ActionItem>, total_bytes: Option<u64>) -> Self {
        ActionReport {
            mode,
            needs_privileges: items.iter().any(|i| i.needs_privileges),
            items,
            total_bytes,
        }
    }

    pub fn mode(&self) -> Mode {
        self.mode
    }

    pub fn needs_privileges(&self) -> bool {
        self.needs_privileges
    }

    pub fn items(&self) -> &[ActionItem] {
        &self.items
    }

    pub fn total_bytes(&self) -> Option<u64> {
        self.total_bytes
    }

    pub fn exit_code(&self) -> i32 {
        privileges_exit_code(self.mode, self.items.iter().map(|i| (i.status, &i.detail)))
    }
}

impl SoftwareReport {
    /// `needs_privileges` sale de `items` (v1.md §5.4): algún elemento es `Some(true)`.
    pub fn new(mode: Mode, items: Vec<SoftwareItem>, total_bytes: Option<u64>) -> Self {
        SoftwareReport {
            mode,
            needs_privileges: items.iter().any(|i| i.needs_privileges == Some(true)),
            items,
            total_bytes,
        }
    }

    pub fn mode(&self) -> Mode {
        self.mode
    }

    pub fn needs_privileges(&self) -> bool {
        self.needs_privileges
    }

    pub fn items(&self) -> &[SoftwareItem] {
        &self.items
    }

    pub fn total_bytes(&self) -> Option<u64> {
        self.total_bytes
    }

    pub fn exit_code(&self) -> i32 {
        privileges_exit_code(self.mode, self.items.iter().map(|i| (i.status, &i.detail)))
    }
}

// ---------------------------------------------------------------------------------------------
// core (12.8) y doctor (12.9)

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Platform {
    pub os: String,
    pub arch: String,
}

impl Platform {
    pub fn current() -> Platform {
        Platform {
            os: std::env::consts::OS.to_string(),
            arch: std::env::consts::ARCH.to_string(),
        }
    }
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Installed {
    pub version: String,
    pub mole_version: String,
    pub mole_ref: String,
    pub mole_commit: String,
    pub patches: Vec<String>,
    pub path: String,
    /// `verified` o `unsigned`.
    pub signature: String,
    pub installed_at: String,
    /// Origen cuando no es un paquete firmado de Crewdeck: `github:tw93/Mole` (release oficial
    /// con los parches de Crewdeck aplicados en esta máquina). Ausente en los paquetes propios.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub origin: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct CoreSource {
    /// `folder`, `https` o `github`.
    pub kind: String,
    pub location: String,
    /// `flag`, `config` o `default`.
    pub from: String,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Available {
    pub checked: bool,
    pub version: Option<String>,
    pub newer: Option<bool>,
    pub compatible: Option<bool>,
    pub error: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct CoreStatus {
    pub platform: Platform,
    pub installed: Option<Installed>,
    pub previous: Option<Installed>,
    pub source: Option<CoreSource>,
    pub available: Available,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum UpdateResult {
    Updated,
    AlreadyCurrent,
    Reinstalled,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Smoke {
    pub version: bool,
    pub status_json: bool,
    pub analyze_json: bool,
    pub sudo_blocked: bool,
    pub update_guard: bool,
    /// `mo clean --dry-run --json` con `HOME` de scratch cumple el contrato v1. Solo lo prueba
    /// la instalación desde la release oficial de Mole.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub clean_json: Option<bool>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct CoreUpdate {
    pub result: UpdateResult,
    pub from: Option<Installed>,
    pub to: Installed,
    /// `verified` o `unsigned`.
    pub signature: String,
    pub smoke: Smoke,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct CoreRollback {
    pub from: Installed,
    pub to: Installed,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum CheckStatus {
    Ok,
    Warn,
    Error,
    Skipped,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Check {
    pub id: String,
    pub status: CheckStatus,
    pub detail: Option<String>,
    pub hint: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct DoctorSummary {
    pub ok: u32,
    pub warn: u32,
    pub error: u32,
    pub skipped: u32,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct DoctorReport {
    pub summary: DoctorSummary,
    pub checks: Vec<Check>,
}

impl DoctorReport {
    pub fn from_checks(checks: Vec<Check>) -> DoctorReport {
        let count = |s| checks.iter().filter(|c| c.status == s).count() as u32;
        DoctorReport {
            summary: DoctorSummary {
                ok: count(CheckStatus::Ok),
                warn: count(CheckStatus::Warn),
                error: count(CheckStatus::Error),
                skipped: count(CheckStatus::Skipped),
            },
            checks,
        }
    }
}
