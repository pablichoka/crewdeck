//! `MoleBackend`: el único backend, para macOS y Linux. Ejecuta el `mo` instalado (C-20) con el
//! entorno de P-08 y traduce su salida al contrato v1. Mole sale con 0 y salida vacía si falta
//! un fichero de `lib/`, así que se valida la salida y no solo el código (v1.md §0).

use super::mole_map::{action, analyze, software, status};
use super::{nosudo, Backend, Cmd};
use crate::config::{data_dir, Config};
use crate::contract::*;
use crate::error::Error;
use std::ffi::OsString;
use std::io::Read;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::process::{CommandExt, ExitStatusExt};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, ExitStatus, Stdio};
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::mpsc::{self, Receiver};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use wait_timeout::ChildExt;

/// Tiempos máximos por orden (P-04).
pub const TIMEOUT_STATUS: Duration = Duration::from_secs(30);
pub const TIMEOUT_ANALYZE: Duration = Duration::from_secs(600);
/// P-04 dice 600 s, pero `clean --dry-run` tarda 8-9 min en macOS (recon macOS): cambio sobre P-04.
pub const TIMEOUT_CLEAN: Duration = Duration::from_secs(1200);
pub const TIMEOUT_OPTIMIZE: Duration = Duration::from_secs(600);
pub const TIMEOUT_UNINSTALL_LIST: Duration = Duration::from_secs(120);
/// `uninstall --yes` no está en P-04: mismo tope que `clean` y `optimize` normales.
pub const TIMEOUT_UNINSTALL: Duration = Duration::from_secs(600);

/// Variable de entorno con la ruta de `mo` (C-20).
pub const ENV_MOLE: &str = "CREWDECK_MOLE";

/// Tiempo extra para vaciar los pipes cuando `mo` ya salió pero un nieto sigue con ellos abiertos.
const DRAIN_GRACE: Duration = Duration::from_secs(2);

// ---------------------------------------------------------------------------------------------
// Resolución de `mo` (C-20)

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MoSource {
    /// `CREWDECK_MOLE`.
    Env,
    /// `mole_path` de `config.toml`.
    Config,
    /// `<datos>/current/mo`.
    Current,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Located {
    pub path: PathBuf,
    pub source: MoSource,
}

/// `CREWDECK_MOLE` > `mole_path` > `<datos>/current/mo` > `backend_unavailable` (5). Gana la
/// primera fuente definida: si apunta a algo que no existe es un error, no se salta a la
/// siguiente (el usuario la fijó a propósito).
pub fn locate_with(
    env: Option<OsString>,
    configured: Option<&Path>,
    datos: Option<&Path>,
) -> Result<Located, Error> {
    let (path, source) = match (env.filter(|v| !v.is_empty()), configured, datos) {
        (Some(p), _, _) => (PathBuf::from(p), MoSource::Env),
        (None, Some(p), _) => (p.to_path_buf(), MoSource::Config),
        (None, None, Some(d)) => (d.join("current").join("mo"), MoSource::Current),
        (None, None, None) => {
            return Err(Error::BackendUnavailable(
                "no se encuentra `mo`: define CREWDECK_MOLE o `mole_path`, o instala Mole con `crewdeck core update`"
                    .to_string(),
            ))
        }
    };
    if path.is_file() {
        return Ok(Located { path, source });
    }
    let p = path.display();
    Err(Error::BackendUnavailable(match source {
        MoSource::Env => format!("{ENV_MOLE} apunta a `{p}`, que no es un fichero"),
        MoSource::Config => format!("`mole_path` apunta a `{p}`, que no es un fichero"),
        MoSource::Current => {
            format!("Mole no está instalado (`{p}` no existe): ejecuta `crewdeck core update`")
        }
    }))
}

pub fn locate(cfg: &Config) -> Result<Located, Error> {
    locate_with(
        std::env::var_os(ENV_MOLE),
        cfg.mole_path.as_deref(),
        data_dir().as_deref(),
    )
}

// ---------------------------------------------------------------------------------------------
// Ejecución

/// `mo` con el entorno de P-08: el `sudo` falso delante en el `PATH`, `MOLE_NO_SUDO=1` (Linux
/// lo respeta; en macOS no hace nada) y `MO_NO_OPLOG=1`. Nunca lleva `-y`. Sirve para cualquier
/// `mo`, no solo `current`; los argumentos y la redirección de stdio los pone quien llama.
pub fn mole_command(mo: &Path, shim_dir: &Path) -> Command {
    let mut path = shim_dir.as_os_str().to_owned();
    path.push(":");
    path.push(
        std::env::var_os("PATH")
            .filter(|p| !p.is_empty())
            .unwrap_or_else(|| "/usr/bin:/bin".into()),
    );
    let mut cmd = Command::new(mo);
    cmd.env("PATH", path)
        .env("MOLE_NO_SUDO", "1")
        .env("MO_NO_OPLOG", "1");
    cmd
}

#[derive(Debug)]
pub struct Captured {
    /// `mo analyze --json /ruta`, para los mensajes.
    pub label: String,
    pub stdout: Vec<u8>,
    pub stderr: Vec<u8>,
    pub status: ExitStatus,
}

impl Captured {
    /// `backend_failed` por un código distinto de 0 (o una señal), con el final de stderr.
    fn failure(&self) -> Error {
        let how = match (self.status.code(), self.status.signal()) {
            (Some(c), _) => format!("salió con código {c}"),
            (None, Some(s)) => format!("terminó por la señal {s}"),
            (None, None) => "terminó sin código".to_string(),
        };
        let err = String::from_utf8_lossy(&self.stderr);
        let err = err.trim();
        let skip = err.chars().count().saturating_sub(400);
        let tail: String = err.chars().skip(skip).collect();
        let sep = if tail.is_empty() { "" } else { ": " };
        Error::BackendFailed(format!("`{}` {how}{sep}{tail}", self.label))
    }
}

struct Drain {
    buf: Arc<Mutex<Vec<u8>>>,
    done: Receiver<()>,
}

/// Lee un pipe entero en un hilo (el JSON de `clean` en macOS pasa de 300 KB: sin esto el pipe
/// se llena y `mo` se bloquea).
fn drain(pipe: Option<impl Read + Send + 'static>) -> Drain {
    let buf = Arc::new(Mutex::new(Vec::new()));
    let (tx, done) = mpsc::channel();
    let sink = Arc::clone(&buf);
    std::thread::spawn(move || {
        if let Some(mut r) = pipe {
            let mut chunk = [0u8; 16 * 1024];
            while let Ok(n) = r.read(&mut chunk) {
                if n == 0 {
                    break;
                }
                sink.lock().unwrap().extend_from_slice(&chunk[..n]);
            }
        }
        let _ = tx.send(());
    });
    Drain { buf, done }
}

impl Drain {
    fn finish(self) -> Vec<u8> {
        let _ = self.done.recv_timeout(DRAIN_GRACE);
        std::mem::take(&mut *self.buf.lock().unwrap())
    }
}

fn label(cmd: &Command) -> String {
    let prog = Path::new(cmd.get_program())
        .file_name()
        .unwrap_or(cmd.get_program());
    std::iter::once(prog)
        .chain(cmd.get_args())
        .map(|a| a.to_string_lossy())
        .collect::<Vec<_>>()
        .join(" ")
}

// Cancelación: SIGTERM o SIGINT mientras corre `mo` terminan su grupo y `crewdeck` sale con 128+señal.
/// Grupo del `mo` en marcha (0 si no hay ninguno). Lo lee el manejador de señales.
static MO_GROUP: AtomicI32 = AtomicI32::new(0);
/// Señal recibida (0 si ninguna). Solo la escribe el manejador.
static CANCEL_SIGNAL: AtomicI32 = AtomicI32::new(0);
/// Ejecuciones activas y manejadores previos, para restaurarlos al terminar la última.
static HANDLERS: Mutex<(usize, Option<[libc::sigaction; 2]>)> = Mutex::new((0, None));
const CANCEL_SIGNALS: [libc::c_int; 2] = [libc::SIGTERM, libc::SIGINT];
/// Tiempo que se deja a `mo` para salir tras `SIGTERM` antes de `SIGKILL`.
const CANCEL_GRACE: Duration = Duration::from_secs(2);
const POLL_SLICE: Duration = Duration::from_millis(100);

extern "C" fn on_cancel(sig: libc::c_int) {
    // Solo llamadas async-signal-safe: lectura y escritura atómicas y kill(2). Se usa `kill(-grupo)` y no
    // `killpg`: POSIX.1-2008 (y `sigaction(2)` de macOS) lista `kill` como async-signal-safe, pero `killpg` no
    // figura hasta POSIX.1-2024 (`signal-safety(7)` no existe en macOS). `kill(-pgid, sig)` hace lo mismo.
    let group = MO_GROUP.load(Ordering::SeqCst);
    if group > 0 {
        // SAFETY: kill es async-signal-safe y solo manda una señal al grupo de `mo`.
        unsafe { libc::kill(-group, libc::SIGTERM) };
    }
    CANCEL_SIGNAL.store(sig, Ordering::SeqCst);
}

/// Instala los manejadores mientras haya alguna ejecución; fuera de ellas `crewdeck` muere con
/// la señal como siempre.
struct CancelGuard;

impl CancelGuard {
    fn install() -> CancelGuard {
        let mut st = HANDLERS.lock().unwrap_or_else(|e| e.into_inner());
        if st.0 == 0 {
            // SAFETY: sigaction con estructuras inicializadas a cero y un manejador `extern "C"`.
            let old = unsafe {
                let mut act: libc::sigaction = std::mem::zeroed();
                act.sa_sigaction = on_cancel as extern "C" fn(libc::c_int) as usize;
                act.sa_flags = libc::SA_RESTART;
                libc::sigemptyset(&mut act.sa_mask);
                let mut old: [libc::sigaction; 2] = std::mem::zeroed();
                for (i, sig) in CANCEL_SIGNALS.iter().enumerate() {
                    libc::sigaction(*sig, &act, &mut old[i]);
                }
                old
            };
            st.1 = Some(old);
        }
        st.0 += 1;
        CancelGuard
    }
}

impl Drop for CancelGuard {
    fn drop(&mut self) {
        let mut st = HANDLERS.lock().unwrap_or_else(|e| e.into_inner());
        st.0 -= 1;
        if st.0 == 0 {
            if let Some(old) = st.1.take() {
                for (i, sig) in CANCEL_SIGNALS.iter().enumerate() {
                    // SAFETY: restaura lo que devolvió sigaction al instalar.
                    unsafe { libc::sigaction(*sig, &old[i], std::ptr::null_mut()) };
                }
            }
        }
    }
}

/// Cancelación que no mata el proceso (servidor MCP, `notifications/cancelled`): mientras esté
/// marcada, `run_captured` termina el grupo de `mo` y devuelve `backend_failed`. Quien la marca
/// la limpia con [`reset_cancel`] antes de cada operación.
static CANCEL_REQUESTED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

pub fn request_cancel() {
    CANCEL_REQUESTED.store(true, Ordering::SeqCst);
}

pub fn reset_cancel() {
    CANCEL_REQUESTED.store(false, Ordering::SeqCst);
}

pub fn cancel_requested() -> bool {
    CANCEL_REQUESTED.load(Ordering::SeqCst)
}

/// SIGTERM al grupo, SIGKILL tras la gracia y recogida del líder.
fn terminate_group(child: &mut Child) {
    let group = child.id() as libc::pid_t;
    // SAFETY: el líder no está recogido, así que su pid sigue reservado al grupo que creamos.
    unsafe { libc::killpg(group, libc::SIGTERM) };
    let end = Instant::now() + CANCEL_GRACE;
    while Instant::now() < end && !matches!(child.try_wait(), Ok(Some(_))) {
        std::thread::sleep(Duration::from_millis(20));
    }
    // SAFETY: igual que arriba; barre a los nietos que sigan vivos.
    unsafe { libc::killpg(group, libc::SIGKILL) };
    let _ = child.wait();
}

/// Termina el grupo de `mo` (SIGTERM, y SIGKILL tras la gracia) y sale con 128+señal.
fn cancel(child: &mut Child, sig: i32) -> ! {
    let group = child.id() as libc::pid_t;
    // SAFETY: el líder no está recogido, así que su pid sigue reservado al grupo que creamos.
    unsafe { libc::killpg(group, libc::SIGTERM) };
    let end = Instant::now() + CANCEL_GRACE;
    while Instant::now() < end && !matches!(child.try_wait(), Ok(Some(_))) {
        std::thread::sleep(Duration::from_millis(20));
    }
    // SAFETY: igual que arriba; barre a los nietos que sigan vivos. Sin carrera real con el `try_wait` de
    // arriba: aunque haya recogido al líder, el pid sigue reservado mientras quede algún miembro del grupo
    // (POSIX), y si no queda ninguno `killpg` devuelve ESRCH; que ese pid se reutilice como líder de otro
    // grupo en esos milisegundos no es realista. Invertir el orden dejaría zombis, así que se deja así.
    unsafe { libc::killpg(group, libc::SIGKILL) };
    let _ = child.wait();
    std::process::exit(128 + sig);
}

/// Ejecuta sin TTY (stdin a `/dev/null`) y captura stdout y stderr. `mo` va en su propio grupo
/// de procesos: al agotar el tiempo se mata el grupo entero (Mole lanza bash y binarios Go). Si
/// llega SIGTERM o SIGINT, se termina el grupo y el proceso sale con 143 o 130 (v1.md §2).
pub fn run_captured(mut cmd: Command, timeout: Duration) -> Result<Captured, Error> {
    let label = label(&cmd);
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0);
    let _guard = CancelGuard::install();
    let mut child = cmd
        .spawn()
        .map_err(|e| Error::BackendFailed(format!("no se pudo ejecutar `{label}`: {e}")))?;
    MO_GROUP.store(child.id() as i32, Ordering::SeqCst);
    let (out, err) = (drain(child.stdout.take()), drain(child.stderr.take()));
    let deadline = Instant::now() + timeout;
    let waited = loop {
        let sig = CANCEL_SIGNAL.load(Ordering::SeqCst);
        if sig != 0 {
            cancel(&mut child, sig);
        }
        if cancel_requested() {
            terminate_group(&mut child);
            MO_GROUP.store(0, Ordering::SeqCst);
            let _ = (out.finish(), err.finish());
            return Err(Error::BackendFailed(format!("`{label}` cancelado")));
        }
        let left = deadline.saturating_duration_since(Instant::now());
        match child.wait_timeout(left.min(POLL_SLICE)) {
            Ok(None) if left > POLL_SLICE => {}
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
            other => break other,
        }
    };
    let sig = CANCEL_SIGNAL.load(Ordering::SeqCst);
    if sig != 0 {
        // El manejador ya mató el grupo y `mo` salió antes de que mirásemos la marca.
        cancel(&mut child, sig);
    }
    MO_GROUP.store(0, Ordering::SeqCst);
    if !matches!(waited, Ok(Some(_))) {
        // Sin reaping aún, el pid del líder sigue reservado: no hay riesgo de matar otro grupo.
        // SAFETY: killpg solo manda una señal; el grupo es el que creamos arriba.
        unsafe { libc::killpg(child.id() as libc::pid_t, libc::SIGKILL) };
        let _ = child.wait();
    }
    let (stdout, stderr) = (out.finish(), err.finish());
    match waited {
        Ok(Some(status)) => Ok(Captured {
            label,
            stdout,
            stderr,
            status,
        }),
        Ok(None) => Err(Error::BackendFailed(format!(
            "`{label}` agotó el tiempo ({} s)",
            timeout.as_secs()
        ))),
        Err(e) => Err(Error::BackendFailed(format!(
            "no se pudo esperar a `{label}`: {e}"
        ))),
    }
}

/// Salida de un `mo` que debe terminar con 0 y dejar algo en stdout.
fn run_ok(cmd: Command, timeout: Duration) -> Result<Vec<u8>, Error> {
    let cap = run_captured(cmd, timeout)?;
    if !cap.status.success() {
        return Err(cap.failure());
    }
    non_empty(cap)
}

fn non_empty(cap: Captured) -> Result<Vec<u8>, Error> {
    if cap.stdout.trim_ascii().is_empty() {
        return Err(Error::BackendFailed(format!(
            "`{}` salió sin salida: falta algún fichero del paquete de Mole",
            cap.label
        )));
    }
    Ok(cap.stdout)
}

/// Una ruta que empieza por `-` pasaría por opción; `./` la deja como ruta.
fn path_arg(path: &Path) -> PathBuf {
    if path.as_os_str().as_bytes().first() == Some(&b'-') {
        Path::new(".").join(path)
    } else {
        path.to_path_buf()
    }
}

// ---------------------------------------------------------------------------------------------
// API pública para R21 (`core update` y `doctor`): ejecutan y mapean un `mo` cualquiera.

pub fn status_json(mo: &Path, shim_dir: &Path) -> Result<Status, Error> {
    let mut cmd = mole_command(mo, shim_dir);
    cmd.args(["status", "--json"]);
    let mut s = status::map(&run_ok(cmd, TIMEOUT_STATUS)?)?;
    status::apply_real_free(&mut s, &status::real_free_bytes);
    Ok(s)
}

pub fn analyze_json(mo: &Path, shim_dir: &Path, path: &Path) -> Result<Analyze, Error> {
    let mut cmd = mole_command(mo, shim_dir);
    cmd.args(["analyze", "--json"]).arg(path_arg(path));
    let mut a = analyze::map(&run_ok(cmd, TIMEOUT_ANALYZE)?, &analyze::read_head)?;
    if a.scan_status != ScanStatus::Complete {
        // Mole no dice qué carpetas fallaron: se localizan solo bajo lo que marcó incompleto.
        let mut roots: Vec<PathBuf> = a
            .entries
            .iter()
            .filter(|e| e.is_dir && e.scan_status != ScanStatus::Complete)
            .map(|e| PathBuf::from(&e.path))
            .collect();
        if roots.is_empty() {
            roots.push(PathBuf::from(&a.path));
        }
        // SAFETY: geteuid no tiene precondiciones.
        let euid = unsafe { libc::geteuid() };
        a.unread = crate::access::unread_dirs(&roots, crate::access::PROBE_BUDGET, euid);
    }
    Ok(a)
}

// ---------------------------------------------------------------------------------------------
// clean | optimize | software

/// Un `mo` anterior al parche 0002 no conoce `--json` (v1.md §3): `unsupported_on_platform`.
fn lacks_json_flag(stderr: &[u8]) -> bool {
    let s = String::from_utf8_lossy(stderr);
    s.contains("Unknown option") && s.contains("--json")
}

fn action_json(
    mo: &Path,
    shim_dir: &Path,
    command: &str,
    apply: bool,
) -> Result<ActionReport, Error> {
    let mut cmd = mole_command(mo, shim_dir);
    cmd.arg(command);
    if !apply {
        cmd.arg("--dry-run");
    }
    cmd.arg("--json");
    let timeout = if command == "clean" {
        TIMEOUT_CLEAN
    } else {
        TIMEOUT_OPTIMIZE
    };
    let cap = run_captured(cmd, timeout)?;
    if cap.stdout.trim_ascii().is_empty() {
        if lacks_json_flag(&cap.stderr) {
            return Err(Error::UnsupportedOnPlatform(format!(
                "el paquete de Mole instalado no trae `{command} --json` (parche 0002): actualiza con `crewdeck core update`"
            )));
        }
        return Err(if cap.status.success() {
            non_empty(cap).unwrap_err()
        } else {
            cap.failure()
        });
    }
    // `optimize` sale con 1 si una tarea falló y aun así imprime el informe: manda el informe.
    let mode = if apply { Mode::Applied } else { Mode::Preview };
    action::map(&cap.stdout, command, mode)
}

fn software_list(mo: &Path, shim_dir: &Path) -> Result<SoftwareReport, Error> {
    let mut cmd = mole_command(mo, shim_dir);
    cmd.args(["uninstall", "--list"]);
    software::map_list(&run_ok(cmd, TIMEOUT_UNINSTALL_LIST)?)
}

fn software_apply(mo: &Path, shim_dir: &Path, ids: &[String]) -> Result<SoftwareReport, Error> {
    let listed = software_list(mo, shim_dir)?;
    let mut wanted: Vec<String> = Vec::new();
    for id in ids {
        if !listed.items().iter().any(|i| &i.id == id) {
            return Err(Error::Usage(format!(
                "{id} no está en la lista de `crewdeck software`"
            )));
        }
        if !wanted.contains(id) {
            wanted.push(id.clone());
        }
    }
    let mut cmd = mole_command(mo, shim_dir);
    cmd.args(["uninstall", "--yes"]);
    cmd.args(
        wanted
            .iter()
            .map(|id| id.strip_prefix("app:").unwrap_or(id)),
    );
    let cap = run_captured(cmd, TIMEOUT_UNINSTALL)?;
    software::map_apply(&listed, &wanted, &cap.stdout).map_err(|e| {
        if cap.status.success() {
            e
        } else {
            cap.failure()
        }
    })
}

// ---------------------------------------------------------------------------------------------
// Modo humano

/// Argumentos de `mo` para el modo humano: vista previa por defecto (`clean` → `--dry-run`),
/// `--apply` ejecuta de verdad. `software` abre la TUI de `mo uninstall` en los dos SO: ahí el
/// usuario elige y confirma.
pub fn human_args(cmd: Cmd, apply: bool, path: Option<&Path>) -> Vec<OsString> {
    let mut args: Vec<OsString> = Vec::new();
    match cmd {
        Cmd::Status => args.push("status".into()),
        Cmd::Analyze => {
            args.push("analyze".into());
            args.extend(path.map(|p| path_arg(p).into_os_string()));
        }
        Cmd::Clean | Cmd::Optimize => {
            let name = if cmd == Cmd::Clean {
                "clean"
            } else {
                "optimize"
            };
            args.push(name.into());
            if !apply {
                args.push("--dry-run".into());
            }
        }
        Cmd::Software => args.push("uninstall".into()),
    }
    args
}

// ---------------------------------------------------------------------------------------------

#[derive(Debug, Clone)]
pub struct MoleBackend {
    mo: PathBuf,
    shim_dir: PathBuf,
    os: Option<Os>,
}

impl MoleBackend {
    /// Resuelve `mo` (C-20) y deja listo el `sudo` falso en `<datos>`.
    pub fn new(cfg: &Config) -> Result<Self, Error> {
        let located = locate(cfg)?;
        let datos = data_dir().ok_or_else(|| {
            Error::BackendUnavailable(
                "no se puede ubicar `<datos>`: define HOME o XDG_DATA_HOME".to_string(),
            )
        })?;
        Ok(Self::with_mo(located.path, nosudo::ensure(&datos)?))
    }

    /// Para un `mo` y un directorio de `sudo` ya conocidos.
    pub fn with_mo(mo: PathBuf, shim_dir: PathBuf) -> Self {
        MoleBackend {
            mo,
            shim_dir,
            os: Os::current(),
        }
    }

    /// Cambia el SO que se supone (solo cambia `software --apply`; los mapeos no dependen de él).
    pub fn with_os(mut self, os: Option<Os>) -> Self {
        self.os = os;
        self
    }
}

impl Backend for MoleBackend {
    fn kind(&self) -> BackendKind {
        BackendKind::Mole
    }

    fn status(&self) -> Result<Status, Error> {
        status_json(&self.mo, &self.shim_dir)
    }

    fn analyze(&self, path: &Path) -> Result<Analyze, Error> {
        analyze_json(&self.mo, &self.shim_dir, path)
    }

    fn clean(&self, apply: bool) -> Result<ActionReport, Error> {
        action_json(&self.mo, &self.shim_dir, "clean", apply)
    }

    fn software(&self, apply: bool, ids: &[String]) -> Result<SoftwareReport, Error> {
        if !apply {
            return software_list(&self.mo, &self.shim_dir);
        }
        if self.os == Some(Os::Macos) {
            return Err(Error::UnsupportedOnPlatform(
                "`software --apply` no existe en macOS: `mo uninstall` no tiene --yes y el borrado real exige terminal; usa `crewdeck software` sin --json"
                    .to_string(),
            ));
        }
        software_apply(&self.mo, &self.shim_dir, ids)
    }

    fn optimize(&self, apply: bool) -> Result<ActionReport, Error> {
        action_json(&self.mo, &self.shim_dir, "optimize", apply)
    }

    /// Sustituye el proceso por `mo` (`exec`): hereda el TTY y las señales llegan a Mole sin que
    /// crewdeck quede entre medias. Solo vuelve si `exec` falla.
    fn interactive(&self, cmd: Cmd, apply: bool, path: Option<&Path>) -> Result<i32, Error> {
        let mut c = mole_command(&self.mo, &self.shim_dir);
        c.args(human_args(cmd, apply, path));
        let e = c.exec();
        Err(Error::BackendFailed(format!(
            "no se pudo ejecutar `{}`: {e}",
            self.mo.display()
        )))
    }
}
