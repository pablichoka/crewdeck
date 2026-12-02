//! Clasificador de ficheros (`kind` del contrato, 6.6 del plan).
//!
//! Orden de resolución: nombre exacto → extensión compuesta más larga → extensión simple
//! (sin distinguir mayúsculas) → firma de los primeros bytes → `other`.
//! Los datos son `core/data/filetypes.toml` (generado por `tools/gen_filetypes/`) más
//! `core/data/filetypes.overrides.toml` (a mano; gana siempre), ambos compilados dentro del binario.

use crate::contract::Kind;
use crate::error::Error;
use serde::Deserialize;
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::Read;
use std::path::Path;
use std::sync::OnceLock;

pub const BUILTIN_DATA: &str = include_str!("../data/filetypes.toml");
pub const BUILTIN_OVERRIDES: &str = include_str!("../data/filetypes.overrides.toml");

/// Versión del formato de los ficheros de datos.
pub const DATA_SCHEMA_VERSION: u32 = 1;

/// Bytes que lee `coverage` de cada fichero para la firma (MPEG-TS necesita 189).
const HEAD_LEN: usize = 512;
/// Componentes máximos de una extensión compuesta (`tar.gz` = 2).
const MAX_COMPOUND_PARTS: usize = 3;

const OTHER: &str = "other";

/// Forma de los dos ficheros de datos.
#[derive(Debug, Default, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DataFile {
    pub schema_version: u32,
    #[serde(default)]
    pub categories: HashMap<String, CategoryDef>,
    /// Clave en minúsculas, sin punto.
    #[serde(default)]
    pub extensions: HashMap<String, String>,
    #[serde(default)]
    pub compound: HashMap<String, String>,
    /// Nombre de fichero exacto (distingue mayúsculas).
    #[serde(default)]
    pub names: HashMap<String, String>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CategoryDef {
    pub label: String,
}

pub fn parse_data(text: &str) -> Result<DataFile, Error> {
    let data: DataFile = toml::from_str(text)
        .map_err(|e| Error::Internal(format!("datos de tipos de fichero inválidos: {e}")))?;
    if data.schema_version != DATA_SCHEMA_VERSION {
        return Err(Error::Internal(format!(
            "datos de tipos de fichero con schema_version {} (se esperaba {DATA_SCHEMA_VERSION})",
            data.schema_version
        )));
    }
    Ok(data)
}

/// Datos ya fusionados: las overrides sustituyen a lo generado, clave a clave.
#[derive(Debug, Default)]
pub struct Catalog {
    labels: HashMap<String, String>,
    extensions: HashMap<String, String>,
    compound: HashMap<String, String>,
    names: HashMap<String, String>,
}

impl Catalog {
    pub fn from_toml(base: &str, overrides: &str) -> Result<Catalog, Error> {
        let mut c = Catalog::default();
        for text in [base, overrides] {
            let d = parse_data(text)?;
            c.labels
                .extend(d.categories.into_iter().map(|(id, def)| (id, def.label)));
            c.extensions.extend(d.extensions);
            c.compound.extend(d.compound);
            c.names.extend(d.names);
        }
        Ok(c)
    }

    /// Catálogo embebido en el binario.
    pub fn builtin() -> &'static Catalog {
        static BUILTIN: OnceLock<Catalog> = OnceLock::new();
        BUILTIN.get_or_init(|| {
            Catalog::from_toml(BUILTIN_DATA, BUILTIN_OVERRIDES)
                .expect("core/data/filetypes*.toml se valida en los tests")
        })
    }

    fn kind(&self, category: &str, extension: Option<&str>) -> Kind {
        Kind {
            category: category.to_string(),
            label: self.labels.get(category).cloned(),
            extension: extension.map(str::to_string),
        }
    }

    pub fn classify(&self, name: &str, is_dir: bool, head: Option<&[u8]>) -> Kind {
        if is_dir {
            return if name.len() > 4 && name.to_lowercase().ends_with(".app") {
                self.kind("app", Some("app"))
            } else {
                self.kind(OTHER, None)
            };
        }
        if let Some(cat) = self.names.get(name) {
            return self.kind(cat, None);
        }
        let lower = name.to_lowercase();
        // El punto inicial (`.gitignore`) no abre una extensión.
        let body = lower.strip_prefix('.').unwrap_or(&lower);
        let starts: Vec<usize> = body.match_indices('.').map(|(i, _)| i + 1).collect();
        // Compuesta: la más larga primero.
        for &s in &starts {
            let suffix = &body[s..];
            let parts = suffix.matches('.').count() + 1;
            if (2..=MAX_COMPOUND_PARTS).contains(&parts) {
                if let Some(cat) = self.compound.get(suffix) {
                    return self.kind(cat, Some(suffix));
                }
            }
        }
        let ext = starts.last().map(|&s| &body[s..]).filter(|e| !e.is_empty());
        if let Some(ext) = ext {
            if let Some(cat) = self.extensions.get(ext) {
                if ext == "ts" && head.is_some_and(is_mpeg_ts) {
                    return self.kind("video", Some(ext));
                }
                return self.kind(cat, Some(ext));
            }
        }
        // Sin extensión (o con una desconocida): firma de los primeros bytes.
        if let Some(cat) = head.and_then(signature) {
            return self.kind(cat, ext);
        }
        self.kind(OTHER, ext)
    }
}

/// Atajo con el catálogo embebido (la firma que usa el CLI).
pub fn classify(name: &str, is_dir: bool, head: Option<&[u8]>) -> Kind {
    Catalog::builtin().classify(name, is_dir, head)
}

/// Paquetes MPEG-TS: byte de sincronía 0x47 cada 188 bytes.
fn is_mpeg_ts(head: &[u8]) -> bool {
    head.len() > 188
        && head[0] == 0x47
        && head[188] == 0x47
        && head.get(376).is_none_or(|b| *b == 0x47)
}

fn signature(head: &[u8]) -> Option<&'static str> {
    const MACHO: [[u8; 4]; 4] = [
        [0xfe, 0xed, 0xfa, 0xce],
        [0xfe, 0xed, 0xfa, 0xcf],
        [0xce, 0xfa, 0xed, 0xfe],
        [0xcf, 0xfa, 0xed, 0xfe],
    ];
    let magic: [u8; 4] = head.get(..4)?.try_into().ok()?;
    if magic == [0xca, 0xfe, 0xba, 0xbe] {
        // Mach-O universal y clase de Java comparten magia: tras ella, la universal trae
        // el nº de arquitecturas (pocas) y Java la versión del formato (>= 45).
        let n = u32::from_be_bytes(head.get(4..8)?.try_into().ok()?);
        return (1..=30).contains(&n).then_some("executable");
    }
    if MACHO.contains(&magic) || magic == [0x7f, b'E', b'L', b'F'] {
        return Some("executable");
    }
    if head.starts_with(b"%PDF") {
        return Some("document");
    }
    if head.starts_with(b"SQLite format 3\0") {
        return Some("database");
    }
    if head.starts_with(b"#!") {
        return Some("code");
    }
    None
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Coverage {
    pub total_bytes: u64,
    pub classified_bytes: u64,
    /// Extensión sin clasificar y sus bytes, de mayor a menor.
    pub unclassified: Vec<(String, u64)>,
}

/// Subcomando oculto `filetypes coverage <ruta>`: recorre la ruta (sin seguir enlaces
/// simbólicos) y suma los bytes de los ficheros regulares según queden clasificados o no.
/// Lo que hay dentro de un `.app` cuenta como clasificado. Lo ilegible se salta.
pub fn coverage(root: &Path) -> Result<Coverage, Error> {
    let meta = fs::symlink_metadata(root)
        .map_err(|e| Error::Usage(format!("no se puede leer {}: {e}", root.display())))?;
    let catalog = Catalog::builtin();
    let mut total = 0u64;
    let mut classified = 0u64;
    let mut by_ext: HashMap<String, u64> = HashMap::new();
    let mut stack = vec![(root.to_path_buf(), meta, false)];
    while let Some((path, meta, in_app)) = stack.pop() {
        let name = path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        if meta.is_dir() {
            let in_app = in_app || catalog.classify(&name, true, None).category == "app";
            let Ok(rd) = fs::read_dir(&path) else {
                continue;
            };
            for entry in rd.flatten() {
                if let Ok(m) = fs::symlink_metadata(entry.path()) {
                    stack.push((entry.path(), m, in_app));
                }
            }
        } else if meta.is_file() {
            let size = meta.len();
            total += size;
            let mut kind = catalog.classify(&name, false, None);
            if kind.category == OTHER && !in_app {
                kind = catalog.classify(&name, false, read_head(&path).as_deref());
            }
            if in_app || kind.category != OTHER {
                classified += size;
            } else {
                let key = kind
                    .extension
                    .unwrap_or_else(|| "(sin extensión)".to_string());
                *by_ext.entry(key).or_insert(0) += size;
            }
        }
    }
    let mut unclassified: Vec<(String, u64)> = by_ext.into_iter().collect();
    unclassified.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    Ok(Coverage {
        total_bytes: total,
        classified_bytes: classified,
        unclassified,
    })
}

fn read_head(path: &Path) -> Option<Vec<u8>> {
    let mut buf = vec![0u8; HEAD_LEN];
    let n = File::open(path).ok()?.read(&mut buf).ok()?;
    buf.truncate(n);
    Some(buf)
}
