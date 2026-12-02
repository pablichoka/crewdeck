//! `crewdeck doctor` (12.9). Firma pública congelada por R4; la implementa R21.

use crate::config::Config;
use crate::contract::{CheckStatus, DoctorReport};
use crate::error::Error;

pub fn run(_cfg: &Config, _online: bool, _from: Option<&str>) -> Result<DoctorReport, Error> {
    Err(Error::NotImplemented(
        "doctor aún no está implementado".to_string(),
    ))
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
