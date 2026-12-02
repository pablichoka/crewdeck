//! Stub (R4). R5 lo sustituye por la ejecución real de `mo`.

use super::{Backend, Cmd};
use crate::config::Config;
use crate::contract::*;
use crate::error::Error;
use std::path::Path;

pub struct MoleBackend;

impl MoleBackend {
    pub fn new(_cfg: &Config) -> Result<Self, Error> {
        Ok(MoleBackend)
    }
}

fn unsupported<T>() -> Result<T, Error> {
    Err(Error::UnsupportedOnPlatform(
        "el backend de Mole aún no está implementado en este build".to_string(),
    ))
}

impl Backend for MoleBackend {
    fn kind(&self) -> BackendKind {
        BackendKind::Mole
    }
    fn status(&self) -> Result<Status, Error> {
        unsupported()
    }
    fn analyze(&self, _path: &Path) -> Result<Analyze, Error> {
        unsupported()
    }
    fn clean(&self, _apply: bool) -> Result<ActionReport, Error> {
        unsupported()
    }
    fn software(&self, _apply: bool, _ids: &[String]) -> Result<SoftwareReport, Error> {
        unsupported()
    }
    fn optimize(&self, _apply: bool) -> Result<ActionReport, Error> {
        unsupported()
    }
    fn interactive(&self, _cmd: Cmd, _apply: bool, _path: Option<&Path>) -> Result<i32, Error> {
        unsupported()
    }
}
