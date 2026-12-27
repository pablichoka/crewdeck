//! `crewdeck snapshots`: las instantáneas locales de Time Machine, lo único de lo «purgable» que se
//! puede borrar a propósito (el resto lo libera macOS cuando le hace falta). Solo macOS, sin sudo.

use crate::backend::mole_map::status::real_free_bytes;
use crate::contract::{ItemStatus, Mode};
use crate::error::Error;
use crate::mcp::apply::{audit, ApplyLock};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::process::{Command, Stdio};

/// Texto literal que `--confirm` debe llevar con `--apply`.
pub const CONFIRM_TEXT: &str = "BORRAR";

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Snapshot {
    /// `AAAA-MM-DD-HHMMSS` en hora local, como la da `tmutil`.
    pub date: String,
    pub status: ItemStatus,
    pub detail: Option<String>,
}

/// `kind: snapshots`.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct SnapshotsReport {
    pub mode: Mode,
    pub items: Vec<Snapshot>,
    /// Libre real en `/` al terminar.
    pub free_bytes: Option<u64>,
    /// Lo que ha subido lo libre; macOS puede seguir liberando un rato después.
    pub freed_bytes: u64,
}

impl SnapshotsReport {
    pub fn exit_code(&self) -> i32 {
        i32::from(self.items.iter().any(|i| i.status == ItemStatus::Failed))
    }
}

/// Ejecuta `tmutil` con esos argumentos: salida estándar, o el error que dio.
type Tmutil<'a> = &'a dyn Fn(&[&str]) -> Result<String, String>;

fn system_tmutil(args: &[&str]) -> Result<String, String> {
    let out = Command::new("/usr/bin/tmutil")
        .args(args)
        .stdin(Stdio::null())
        .output()
        .map_err(|e| format!("tmutil: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
    }
}

fn is_date(s: &str) -> bool {
    s.len() == 17
        && s.bytes().enumerate().all(|(i, b)| match i {
            4 | 7 | 10 => b == b'-',
            _ => b.is_ascii_digit(),
        })
}

fn list(tmutil: Tmutil) -> Result<Vec<String>, Error> {
    let out = tmutil(&["listlocalsnapshotdates", "/"]).map_err(Error::BackendFailed)?;
    Ok(out
        .lines()
        .map(str::trim)
        .filter(|l| is_date(l))
        .map(String::from)
        .collect())
}

fn run_with(
    dates: &[String],
    apply: bool,
    confirm: Option<&str>,
    tmutil: Tmutil,
    free: &dyn Fn() -> Option<u64>,
) -> Result<SnapshotsReport, Error> {
    if apply && (confirm != Some(CONFIRM_TEXT) || dates.is_empty()) {
        return Err(Error::Usage(format!(
            "--apply necesita las fechas a borrar y --confirm {CONFIRM_TEXT}"
        )));
    }
    if let Some(bad) = dates.iter().find(|d| !is_date(d)) {
        return Err(Error::Usage(format!(
            "{bad}: no es una fecha de instantánea"
        )));
    }
    let present = list(tmutil)?;
    let item = |date: &String, status, detail| Snapshot {
        date: date.clone(),
        status,
        detail,
    };
    if !apply {
        return Ok(SnapshotsReport {
            mode: Mode::Preview,
            items: present
                .iter()
                .map(|d| item(d, ItemStatus::Pending, None))
                .collect(),
            free_bytes: free(),
            freed_bytes: 0,
        });
    }
    let before = free();
    // Solo las que el llamador enseñó: una creada después no se toca.
    let items = dates
        .iter()
        .map(|d| {
            if !present.contains(d) {
                return item(d, ItemStatus::Skipped, Some("ya no existe".to_string()));
            }
            match tmutil(&["deletelocalsnapshots", d]) {
                Ok(_) => item(d, ItemStatus::Done, None),
                Err(e) => item(d, ItemStatus::Failed, Some(e)),
            }
        })
        .collect();
    let after = free();
    Ok(SnapshotsReport {
        mode: Mode::Applied,
        items,
        free_bytes: after,
        freed_bytes: after.zip(before).map_or(0, |(a, b)| a.saturating_sub(b)),
    })
}

/// Sin `apply` lista las que hay; con `apply` borra las de `dates` bajo el candado destructivo.
pub fn run(dates: &[String], apply: bool, confirm: Option<&str>) -> Result<SnapshotsReport, Error> {
    if !cfg!(target_os = "macos") {
        return Err(Error::UnsupportedOnPlatform(
            "`snapshots` solo existe en macOS".to_string(),
        ));
    }
    let free = || real_free_bytes("/");
    if !apply {
        return run_with(dates, false, confirm, &system_tmutil, &free);
    }
    let _lock = ApplyLock::acquire()?;
    let r = run_with(dates, true, confirm, &system_tmutil, &free);
    let detail = match &r {
        Ok(rep) => json!({
            "done": rep.items.iter().filter(|i| i.status == ItemStatus::Done).count(),
            "freed_bytes": rep.freed_bytes,
        }),
        Err(e) => json!({ "error": e.kind() }),
    };
    let _ = audit("finished", "snapshots_delete", None, detail);
    r
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    const A: &str = "2026-12-17-113107";
    const B: &str = "2026-12-17-151005";

    fn run_fake(
        dates: &[&str],
        apply: bool,
        confirm: Option<&str>,
    ) -> (Result<SnapshotsReport, Error>, Vec<String>) {
        let calls = RefCell::new(Vec::new());
        let tmutil = |args: &[&str]| {
            calls.borrow_mut().push(args.join(" "));
            match args {
                ["listlocalsnapshotdates", _] => {
                    Ok(format!("Snapshot dates for disk /:\n{A}\n{B}\n"))
                }
                [_, d] if *d == B => Err("no se deja".to_string()),
                _ => Ok(String::new()),
            }
        };
        let dates: Vec<String> = dates.iter().map(|d| d.to_string()).collect();
        let r = run_with(&dates, apply, confirm, &tmutil, &|| Some(10));
        (r, calls.into_inner())
    }

    #[test]
    fn preview_lists_and_deletes_nothing() {
        let (r, calls) = run_fake(&[], false, None);
        let r = r.unwrap();
        assert_eq!(r.items.len(), 2);
        assert!(r.items.iter().all(|i| i.status == ItemStatus::Pending));
        assert_eq!(calls, ["listlocalsnapshotdates /"]);
    }

    #[test]
    fn apply_needs_the_phrase_and_valid_dates_before_touching_tmutil() {
        for (dates, confirm) in [
            (vec![A], None),
            (vec![], Some(CONFIRM_TEXT)),
            (vec!["/"], Some(CONFIRM_TEXT)),
        ] {
            let (r, calls) = run_fake(&dates, true, confirm);
            assert!(matches!(r, Err(Error::Usage(_))), "{dates:?}");
            assert!(calls.is_empty(), "{calls:?}");
        }
    }

    #[test]
    fn apply_deletes_only_what_was_asked_and_reports_each_one() {
        let gone = "2000-01-01-000000";
        let (r, calls) = run_fake(&[B, gone], true, Some(CONFIRM_TEXT));
        let r = r.unwrap();
        let st: Vec<_> = r.items.iter().map(|i| i.status).collect();
        assert_eq!(st, [ItemStatus::Failed, ItemStatus::Skipped]);
        assert_eq!(r.exit_code(), 1);
        assert_eq!(
            calls,
            [
                "listlocalsnapshotdates /".to_string(),
                format!("deletelocalsnapshots {B}")
            ]
        );
    }
}
