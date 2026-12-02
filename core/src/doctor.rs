//! `crewdeck doctor` (12.9). Firma pública congelada por R4; la implementa R21.

use crate::config::Config;
use crate::contract::{Check, CheckStatus, DoctorReport};
use crate::error::Error;

pub fn run(_cfg: &Config, _online: bool, _from: Option<&str>) -> Result<DoctorReport, Error> {
    Err(Error::NotImplemented(
        "doctor aún no está implementado".to_string(),
    ))
}

/// Entrada del CLI. `doctor` existe para diagnosticar, así que no aborta con una config inválida
/// (contracts/v1.md §8): la comprobación `config` sale `error` con el motivo y el resto corre con
/// los valores por defecto.
pub fn run_loaded(
    loaded: Result<Config, Error>,
    online: bool,
    from: Option<&str>,
) -> Result<DoctorReport, Error> {
    let e = match loaded {
        Ok(cfg) => return run(&cfg, online, from),
        Err(e) => e,
    };
    let mut checks = match run(&Config::default(), online, from) {
        Ok(r) => r.checks.into_iter().filter(|c| c.id != "config").collect(),
        // Stub de R4: hasta R21 solo se informa de la config.
        Err(Error::NotImplemented(_)) => Vec::new(),
        Err(other) => return Err(other),
    };
    let bad = Check {
        id: "config".to_string(),
        status: CheckStatus::Error,
        detail: Some(e.to_string()),
        hint: Some("corrige o borra el fichero de configuración".to_string()),
    };
    checks.insert(checks.len().min(1), bad);
    Ok(DoctorReport::from_checks(checks))
}

/// 0 todo `ok` o `skipped`; 8 algún `warn` y ningún `error`; 9 algún `error`.
pub fn exit_code(report: &DoctorReport) -> i32 {
    let any = |s| report.checks.iter().any(|c| c.status == s);
    if any(CheckStatus::Error) {
        9
    } else if any(CheckStatus::Warn) {
        8
    } else {
        0
    }
}
