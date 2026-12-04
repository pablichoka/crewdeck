//! `mo analyze --json <ruta>` → `Analyze` (contracts/v1.md §5.2). `kind` no lo da Mole: lo
//! calcula `filetype::classify_path` con la ruta (incluye las reglas de `[paths]`) y, si hace
//! falta, los primeros bytes del fichero.

use crate::contract::*;
use crate::error::Error;
use crate::filetype;
use serde::Deserialize;
use std::fs::File;
use std::io::Read;
use std::path::Path;

/// Bytes que se leen de un fichero para su firma (MPEG-TS necesita 189).
const HEAD_LEN: usize = 512;

#[derive(Deserialize)]
struct Raw {
    path: String,
    overview: bool,
    scan_status: ScanStatus,
    total_size: u64,
    total_files: Option<u64>,
    entries: Option<Vec<RawEntry>>,
    large_files: Option<Vec<RawLarge>>,
}

#[derive(Deserialize)]
struct RawEntry {
    name: String,
    path: String,
    size: u64,
    is_dir: bool,
    scan_status: ScanStatus,
    insight: Option<bool>,
    cleanable: Option<bool>,
    mounted: Option<bool>,
    last_access: Option<String>,
}

#[derive(Deserialize)]
struct RawLarge {
    name: String,
    path: String,
    size: u64,
}

/// Primeros bytes de un fichero normal; `None` si no existe, es un enlace, un FIFO o no se lee
/// (abrir un FIFO bloquearía).
pub fn read_head(path: &Path) -> Option<Vec<u8>> {
    if !std::fs::symlink_metadata(path).ok()?.is_file() {
        return None;
    }
    let mut buf = vec![0u8; HEAD_LEN];
    let n = File::open(path).ok()?.read(&mut buf).ok()?;
    buf.truncate(n);
    Some(buf)
}

fn kind(path: &str, is_dir: bool, head_of: &dyn Fn(&Path) -> Option<Vec<u8>>) -> Kind {
    let head = if is_dir {
        None
    } else {
        head_of(Path::new(path))
    };
    filetype::classify_path(Path::new(path), is_dir, head.as_deref())
}

pub fn map(stdout: &[u8], head_of: &dyn Fn(&Path) -> Option<Vec<u8>>) -> Result<Analyze, Error> {
    let raw: Raw = serde_json::from_slice(stdout).map_err(|e| {
        Error::BackendFailed(format!(
            "la salida de `mo analyze --json` no cumple el contrato: {e}"
        ))
    })?;
    Ok(Analyze {
        path: raw.path,
        overview: raw.overview,
        scan_status: raw.scan_status,
        total_bytes: raw.total_size,
        total_files: raw.total_files,
        entries: raw
            .entries
            .unwrap_or_default()
            .into_iter()
            .map(|e| Entry {
                kind: kind(&e.path, e.is_dir, head_of),
                name: e.name,
                path: e.path,
                size_bytes: e.size,
                is_dir: e.is_dir,
                scan_status: e.scan_status,
                insight: e.insight,
                cleanable: e.cleanable,
                mounted: e.mounted,
                last_access: e.last_access.filter(|s| !s.is_empty()),
            })
            .collect(),
        large_files: raw.large_files.map(|fs| {
            fs.into_iter()
                .map(|f| LargeFile {
                    kind: kind(&f.path, false, head_of),
                    name: f.name,
                    path: f.path,
                    size_bytes: f.size,
                })
                .collect()
        }),
        unread: Vec::new(),
    })
}
