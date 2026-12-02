//! `crewdeck core` (12.8). Firmas públicas congeladas por R4; las implementa R21.

use crate::config::Config;
use crate::contract::{CoreRollback, CoreStatus, CoreUpdate, Installed};
use crate::error::Error;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CoreArgs {
    pub from: Option<String>,
    pub version: Option<String>,
    pub reinstall: bool,
    pub offline: bool,
}

fn not_implemented<T>(what: &str) -> Result<T, Error> {
    Err(Error::NotImplemented(format!(
        "{what} aún no está implementado"
    )))
}

/// Lee `current`; lo usa `--version` (C-19). Sin paquetes, `Ok(None)`.
pub fn installed(_cfg: &Config) -> Result<Option<Installed>, Error> {
    Ok(None)
}

pub fn status(_cfg: &Config, _args: &CoreArgs) -> Result<CoreStatus, Error> {
    not_implemented("core status")
}

pub fn update(_cfg: &Config, _args: &CoreArgs) -> Result<CoreUpdate, Error> {
    not_implemented("core update")
}

pub fn rollback(_cfg: &Config) -> Result<CoreRollback, Error> {
    not_implemented("core rollback")
}
