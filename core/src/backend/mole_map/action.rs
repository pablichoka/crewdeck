//! `mo clean --json` y `mo optimize --json` (emisor D-05, `docs/recon/d05-emisor.md`) →
//! `ActionReport` (contracts/v1.md §5.3). Los siete campos de cada elemento ya salen del emisor
//! con el nombre del contrato; lo que sobra (`paths`, `outcome`, `messages`, `review`…) se ignora.

use crate::contract::*;
use crate::error::Error;
use serde::Deserialize;

/// Versión del emisor que sabe leer este mapeo.
pub const EMITTER_VERSION: u32 = 1;

#[derive(Deserialize)]
struct Raw {
    emitter_version: u32,
    command: String,
    mode: Mode,
    complete: Option<bool>,
    total_bytes: Option<u64>,
    items: Vec<ActionItem>,
}

/// `command` = `clean` u `optimize`; `mode` = el pedido. Cualquier discrepancia es
/// `backend_failed`: el informe no es el que se encargó.
pub fn map(stdout: &[u8], command: &str, mode: Mode) -> Result<ActionReport, Error> {
    let fail = |why: String| Error::BackendFailed(format!("`mo {command} --json`: {why}"));
    let raw: Raw = serde_json::from_slice(stdout)
        .map_err(|e| fail(format!("la salida no cumple el contrato: {e}")))?;
    if raw.emitter_version != EMITTER_VERSION {
        return Err(fail(format!(
            "emisor versión {} (se esperaba {EMITTER_VERSION})",
            raw.emitter_version
        )));
    }
    if raw.command != command || raw.mode != mode {
        return Err(fail(format!(
            "el informe es de `{}` en modo {:?}, no de `{command}` en modo {mode:?}",
            raw.command, raw.mode
        )));
    }
    if raw.complete == Some(false) {
        return Err(fail("Mole cortó la ejecución a medias".to_string()));
    }
    Ok(ActionReport::new(mode, raw.items, raw.total_bytes))
}
