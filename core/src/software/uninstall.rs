//! `crewdeck software uninstall`: vista previa y, con `apply`, mover a la Papelera el `.app` y los
//! restos elegidos. Ninguna ruta del llamador se toca si no está en la lista que `leftovers`
//! recalcula en el momento; sin sudo (si el `.app` pide
//! administrador y el llamador lo permite, lo mueve Finder, que pide la contraseña); nunca mata la app.

use super::leftovers::{is_running, leftovers, resolve_app};
use super::trash::{finder_trash, move_to_trash, MoveError};
use super::{Leftover, Locations, Role, UninstallItem, UninstallReport};
use crate::contract::{ItemStatus, Mode};
use crate::error::Error;
use crate::mcp::apply::{audit, ApplyLock};
use serde_json::json;
use std::path::{Component, Path, PathBuf};
use std::process::{Command, Stdio};

/// Texto literal que `--confirm` debe llevar con `--apply`.
pub const CONFIRM_TEXT: &str = "DESINSTALAR";

fn normalize(p: &Path) -> Result<PathBuf, Error> {
    if !p.is_absolute() || p.components().any(|c| matches!(c, Component::ParentDir)) {
        return Err(Error::Usage(format!(
            "{}: la ruta debe ser absoluta y sin `..`",
            p.display()
        )));
    }
    Ok(p.components().collect())
}

fn item(path: &str, role: Role, l: Option<&Leftover>, size: Option<u64>) -> UninstallItem {
    UninstallItem {
        path: path.to_string(),
        role,
        confidence: l.map(|l| l.confidence),
        category: l.map(|l| l.category.clone()),
        size_bytes: size,
        status: ItemStatus::Pending,
        trash_path: None,
        detail: None,
    }
}

type Elevate<'a> = &'a dyn Fn(&Path) -> Result<PathBuf, MoveError>;

/// Comprobaciones del entorno que `uninstall` repite justo antes de mover cada ítem. En producción
/// son `ps`, `launchctl` y la señal de parada; las pruebas las sustituyen por falsas.
pub(super) struct Probes<'a> {
    /// `Some(código)` detiene la operación (SIGTERM = 143, SIGINT = 130).
    pub cancel: &'a dyn Fn() -> Option<i32>,
    /// ¿Hay algo ejecutándose desde ese `.app`?
    pub running: &'a dyn Fn(&Path) -> Result<bool, Error>,
    /// ¿Tiene launchd cargado el agente con esa etiqueta (dominio `gui/<uid>`, sin sudo)?
    pub agent_loaded: &'a dyn Fn(&str) -> Result<bool, Error>,
    /// Segundo intento para el `.app` sin permisos: Finder, que pide la contraseña. `None` = no.
    pub elevate: Option<Elevate<'a>>,
}

/// `launchctl print gui/<uid>/<etiqueta>`: salida 0 = cargado; otra salida = no cargado. Sin
/// `launchctl` (no es macOS) no puede haber nada cargado; cualquier otro fallo al lanzarlo es
/// error: ante la duda no se mueve.
fn launchctl_loaded(label: &str) -> Result<bool, Error> {
    // SAFETY: getuid no tiene precondiciones ni puede fallar.
    let uid = unsafe { libc::getuid() };
    match Command::new("launchctl")
        .args(["print", &format!("gui/{uid}/{label}")])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
    {
        Ok(st) => Ok(st.success()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(false),
        Err(e) => Err(Error::Internal(format!("launchctl: {e}"))),
    }
}

/// Con `apply` falso solo planifica. Con `apply` verdadero exige `confirm == CONFIRM_TEXT`.
/// `cancel` se consulta antes de cada movimiento: `Some(código)` detiene la operación y se
/// devuelve el informe PARCIAL (`cancelled: true`, lo movido con su ruta en la Papelera, el resto
/// `pending`); lo ya movido queda en la Papelera. Antes de cada ítem se repite la comprobación de
/// «la app está en ejecución» y, para los `LaunchAgents`, la de «cargado en launchd».
pub fn uninstall(
    loc: &Locations,
    app_arg: &str,
    items: &[PathBuf],
    apply: bool,
    confirm: Option<&str>,
    cancel: &dyn Fn() -> Option<i32>,
    finder_auth: bool,
) -> Result<UninstallReport, Error> {
    uninstall_with(
        loc,
        app_arg,
        items,
        apply,
        confirm,
        &Probes {
            cancel,
            running: &is_running,
            agent_loaded: &launchctl_loaded,
            elevate: finder_auth.then_some(&finder_trash as Elevate),
        },
    )
}

pub(super) fn uninstall_with(
    loc: &Locations,
    app_arg: &str,
    items: &[PathBuf],
    apply: bool,
    confirm: Option<&str>,
    probes: &Probes,
) -> Result<UninstallReport, Error> {
    if apply && confirm != Some(CONFIRM_TEXT) {
        return Err(Error::Usage(format!(
            "--apply necesita --confirm {CONFIRM_TEXT}"
        )));
    }
    let app = resolve_app(loc, app_arg)?;
    let report = leftovers(loc, &app)?;

    // Todo se valida antes de mover nada.
    let mut chosen: Vec<(&Leftover, PathBuf)> = Vec::new();
    let mut gone: Vec<String> = Vec::new();
    for raw in items {
        let p = normalize(raw)?;
        if p == Path::new(&report.app.path) {
            continue;
        }
        match report.leftovers.iter().find(|l| Path::new(&l.path) == p) {
            Some(_) if chosen.iter().any(|(_, q)| *q == p) => {}
            Some(l) => chosen.push((l, p)),
            None if std::fs::symlink_metadata(&p).is_err() => gone.push(p.display().to_string()),
            None => {
                return Err(Error::Usage(format!(
                    "{}: no es un resto candidato de {}; vuelve a pedir `software leftovers`",
                    p.display(),
                    app.bundle_id
                )))
            }
        }
    }

    let mut out: Vec<UninstallItem> = vec![item(
        &report.app.path,
        Role::App,
        None,
        Some(report.app.size_bytes),
    )];
    for (l, _) in &chosen {
        out.push(item(&l.path, Role::Leftover, Some(l), Some(l.size_bytes)));
    }
    for g in gone {
        let mut it = item(&g, Role::Leftover, None, None);
        it.status = ItemStatus::Skipped;
        it.detail = Some("ya no existe".to_string());
        out.push(it);
    }
    let mk = |mode, items, freed_bytes| UninstallReport {
        mode,
        app: report.app.clone(),
        items,
        freed_bytes,
        homebrew_cask: report.homebrew_cask.clone(),
        cancelled: false,
        cancel_code: None,
    };
    if !apply {
        return Ok(mk(Mode::Preview, out, 0));
    }

    let mut freed = 0u64;
    let mut app_failed = false;
    let mut cancel_code = None;
    // Parada a mitad (cancelación o la app se abrió): el resto queda `pending`/`skipped` con su
    // motivo, y el informe de lo ya movido se devuelve igualmente.
    let mut stop: Option<String> = None;
    for it in &mut out {
        if it.status == ItemStatus::Skipped {
            continue;
        }
        if let Some(why) = &stop {
            if cancel_code.is_none() {
                it.status = ItemStatus::Skipped;
            }
            it.detail = Some(why.clone());
            continue;
        }
        if let Some(code) = (probes.cancel)() {
            cancel_code = Some(code);
            stop = Some("cancelado antes de moverlo".to_string());
            it.detail = stop.clone();
            continue;
        }
        if it.role == Role::Leftover && app_failed {
            it.status = ItemStatus::Skipped;
            it.detail = Some("no se movió la app: se deja el resto como está".to_string());
            continue;
        }
        // Justo antes de mover: la app pudo abrirse desde la comprobación anterior.
        match (probes.running)(Path::new(&report.app.path)) {
            Ok(false) => {}
            Ok(true) if it.role == Role::App => {
                return Err(Error::AppRunning(format!(
                    "{} está en ejecución: ciérrala (Crewdeck nunca la cierra por ti) y repite",
                    report.app.name
                )));
            }
            Err(e) if it.role == Role::App => return Err(e),
            other => {
                let why = match other {
                    Err(e) => {
                        format!("no se pudo comprobar si la app está abierta ({e}): no se mueve")
                    }
                    _ => "la app se abrió mientras tanto: no se mueve".to_string(),
                };
                it.status = ItemStatus::Skipped;
                it.detail = Some(why.clone());
                stop = Some(why);
                continue;
            }
        }
        if it.category.as_deref() == Some("launch_agents") {
            let file = Path::new(&it.path)
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default();
            let label = file.strip_suffix(".plist").unwrap_or(&file).to_string();
            // La etiqueta es el nombre del fichero (convención de launchd); un plist con otra
            // `Label` interna no se detecta.
            match (probes.agent_loaded)(&label) {
                Ok(false) => {}
                Ok(true) => {
                    it.status = ItemStatus::Skipped;
                    it.detail = Some(format!(
                        "el agente {label} está cargado en launchd: descárgalo (`launchctl bootout gui/<uid>/{label}`) y repite; no se mueve para no dejarlo huérfano"
                    ));
                    continue;
                }
                Err(e) => {
                    it.status = ItemStatus::Skipped;
                    it.detail = Some(format!(
                        "no se pudo comprobar si {label} está cargado ({e}): no se mueve"
                    ));
                    continue;
                }
            }
        }
        let mut moved = move_to_trash(Path::new(&it.path), &loc.trash);
        if let (Err(MoveError::Permission(_)), Role::App, Some(elevate)) =
            (&moved, it.role, probes.elevate)
        {
            moved = elevate(Path::new(&it.path));
        }
        match moved {
            Ok(dest) => {
                it.status = ItemStatus::Done;
                it.trash_path = Some(dest.display().to_string());
                freed += it.size_bytes.unwrap_or(0);
            }
            Err(MoveError::Missing) if it.role == Role::Leftover => {
                it.status = ItemStatus::Skipped;
                it.detail = Some(MoveError::Missing.reason());
            }
            Err(e @ (MoveError::Permission(_) | MoveError::Finder(_))) if it.role == Role::App => {
                return Err(Error::NeedsPrivileges(format!(
                    "{}: {}. No se movió nada; Crewdeck no usa sudo",
                    it.path,
                    e.reason()
                )));
            }
            Err(e) => {
                it.status = ItemStatus::Failed;
                it.detail = Some(e.reason());
                app_failed |= it.role == Role::App;
            }
        }
    }
    let mut report = mk(Mode::Applied, out, freed);
    report.cancelled = cancel_code.is_some();
    report.cancel_code = cancel_code;
    Ok(report)
}

/// Como [`uninstall`] pero, con `apply`, bajo el candado de una sola operación destructiva (el de
/// `clean`/`optimize` por MCP) y con registro de auditoría local (solo recuentos, sin rutas).
pub fn uninstall_guarded(
    loc: &Locations,
    app_arg: &str,
    items: &[PathBuf],
    apply: bool,
    confirm: Option<&str>,
    cancel: &dyn Fn() -> Option<i32>,
    finder_auth: bool,
) -> Result<UninstallReport, Error> {
    if !apply {
        return uninstall(loc, app_arg, items, false, confirm, cancel, false);
    }
    let _lock = ApplyLock::acquire()?;
    let tool = "software_uninstall";
    let _ = audit("started", tool, None, json!({ "items": items.len() }));
    let r = uninstall(loc, app_arg, items, true, confirm, cancel, finder_auth);
    let (event, detail) = match &r {
        Ok(rep) if rep.cancelled => (
            "cancelled",
            json!({
                "exit": rep.cancel_code,
                "done": rep.items.iter().filter(|i| i.status == ItemStatus::Done).count(),
            }),
        ),
        Ok(rep) => {
            let n = |s| rep.items.iter().filter(|i| i.status == s).count();
            (
                "finished",
                json!({
                    "done": n(ItemStatus::Done),
                    "failed": n(ItemStatus::Failed),
                    "skipped": n(ItemStatus::Skipped),
                    "freed_bytes": rep.freed_bytes,
                }),
            )
        }
        Err(e) => ("failed", json!({ "error": e.kind() })),
    };
    let _ = audit(event, tool, None, detail);
    r
}
