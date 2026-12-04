//! `crewdeck software uninstall`: vista previa y, con `apply`, mover a la Papelera el `.app` y los
//! restos elegidos. Ninguna ruta del llamador se toca si no está en la lista que `leftovers`
//! recalcula en el momento; sin sudo; nunca mata la app.

use super::leftovers::{is_running, leftovers, resolve_app};
use super::trash::{move_to_trash, MoveError};
use super::{Leftover, Locations, Role, UninstallItem, UninstallReport};
use crate::contract::{ItemStatus, Mode};
use crate::error::Error;
use crate::mcp::apply::{audit, ApplyLock};
use serde_json::json;
use std::path::{Component, Path, PathBuf};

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

/// Con `apply` falso solo planifica. Con `apply` verdadero exige `confirm == CONFIRM_TEXT`.
/// `cancel` se consulta antes de cada movimiento: `Some(código)` detiene la operación
/// (`Error::Cancelled`); lo ya movido queda en la Papelera.
pub fn uninstall(
    loc: &Locations,
    app_arg: &str,
    items: &[PathBuf],
    apply: bool,
    confirm: Option<&str>,
    cancel: &dyn Fn() -> Option<i32>,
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
    };
    if !apply {
        return Ok(mk(Mode::Preview, out, 0));
    }

    // Segunda comprobación, ya decidido el apply: la app pudo abrirse mientras tanto.
    if is_running(Path::new(&report.app.path))? {
        return Err(Error::AppRunning(format!(
            "{} está en ejecución: ciérrala (Crewdeck nunca la cierra por ti) y repite",
            report.app.name
        )));
    }
    let mut freed = 0u64;
    let mut app_failed = false;
    for it in &mut out {
        if it.status == ItemStatus::Skipped {
            continue;
        }
        if let Some(code) = cancel() {
            return Err(Error::Cancelled(code));
        }
        if it.role == Role::Leftover && app_failed {
            it.status = ItemStatus::Skipped;
            it.detail = Some("no se movió la app: se deja el resto como está".to_string());
            continue;
        }
        match move_to_trash(Path::new(&it.path), &loc.trash) {
            Ok(dest) => {
                it.status = ItemStatus::Done;
                it.trash_path = Some(dest.display().to_string());
                freed += it.size_bytes.unwrap_or(0);
            }
            Err(MoveError::Missing) if it.role == Role::Leftover => {
                it.status = ItemStatus::Skipped;
                it.detail = Some(MoveError::Missing.reason());
            }
            Err(e @ MoveError::Permission(_)) if it.role == Role::App => {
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
    Ok(mk(Mode::Applied, out, freed))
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
) -> Result<UninstallReport, Error> {
    if !apply {
        return uninstall(loc, app_arg, items, false, confirm, cancel);
    }
    let _lock = ApplyLock::acquire()?;
    let tool = "software_uninstall";
    let _ = audit("started", tool, None, json!({ "items": items.len() }));
    let r = uninstall(loc, app_arg, items, true, confirm, cancel);
    let (event, detail) = match &r {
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
        Err(Error::Cancelled(c)) => ("cancelled", json!({ "exit": c })),
        Err(e) => ("failed", json!({ "error": e.kind() })),
    };
    let _ = audit(event, tool, None, detail);
    r
}
