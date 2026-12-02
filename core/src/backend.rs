//! Un único backend (Mole) para macOS y Linux; no hay `cfg` salvo la ruta por defecto de `mo`.

pub mod mole;
pub mod mole_map;
pub mod nosudo;

use crate::config::Config;
use crate::contract::*;
use crate::error::Error;
use std::path::Path;

/// Comandos que el modo humano delega en la TUI de Mole.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Cmd {
    Status,
    Analyze,
    Clean,
    Software,
    Optimize,
}

pub trait Backend {
    fn kind(&self) -> BackendKind;
    fn status(&self) -> Result<Status, Error>;
    fn analyze(&self, path: &Path) -> Result<Analyze, Error>;
    fn clean(&self, apply: bool) -> Result<ActionReport, Error>;
    /// `ids` = `app:<uninstall_name>`; vacío en vista previa.
    fn software(&self, apply: bool, ids: &[String]) -> Result<SoftwareReport, Error>;
    fn optimize(&self, apply: bool) -> Result<ActionReport, Error>;
    /// Hook del modo humano (T-04): ejecuta `mo` con el TTY heredado y devuelve su código de salida.
    fn interactive(&self, cmd: Cmd, apply: bool, path: Option<&Path>) -> Result<i32, Error>;
}

pub fn current(cfg: &Config) -> Result<Box<dyn Backend>, Error> {
    Ok(Box::new(mole::MoleBackend::new(cfg)?))
}
