//! Clasificador de ficheros (stubs; los rellena R15).

use crate::contract::Kind;
use crate::error::Error;
use std::path::Path;

pub fn classify(_name: &str, _is_dir: bool, _head: Option<&[u8]>) -> Kind {
    Kind {
        category: "other".to_string(),
        label: None,
        extension: None,
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Coverage {
    pub total_bytes: u64,
    pub classified_bytes: u64,
    /// Extensión sin clasificar y sus bytes, de mayor a menor.
    pub unclassified: Vec<(String, u64)>,
}

/// Subcomando oculto `filetypes coverage <ruta>`.
pub fn coverage(_root: &Path) -> Result<Coverage, Error> {
    Err(Error::NotImplemented(
        "filetypes coverage aún no está implementado".to_string(),
    ))
}
