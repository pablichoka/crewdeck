//! La serie de parches de Crewdeck sobre el Mole oficial (`patches/<so>/`, U1). Vive en el repo
//! con su orden y sus metadatos (`series.json`) y viaja **dentro del binario** (`include_bytes`),
//! así que `crewdeck core update` funciona sin el repo. Nunca se instala un Mole oficial sin
//! pasar por aquí: si un parche no aplica, no se instala nada.
//!
//! Se aplica con `patch(1)` (viene con macOS y con cualquier Linux) sobre una copia en staging:
//! `-p1 -N -f`, sin copias de seguridad ni preguntas, y con un fuzz máximo (`max_fuzz`) por
//! debajo del valor por defecto de `patch`, para no aceptar contextos que ya no significan lo
//! mismo. El desplazamiento de líneas (offset) sí se admite: es lo normal entre versiones.

use super::util::sha256_hex;
use crate::error::Error;
use serde::Deserialize;
use std::path::Path;
use std::process::{Command, Stdio};

const SERIES_JSON: &str = include_str!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../patches/macos/series.json"
));
const P0001: &[u8] = include_bytes!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../patches/macos/0001-no-self-update.patch"
));
const P0002: &[u8] = include_bytes!(concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../patches/macos/0002-json-events.patch"
));

#[derive(Deserialize, Debug, Clone)]
pub struct Tested {
    pub tag: String,
    pub commit: String,
}

#[derive(Deserialize, Debug, Clone)]
struct PatchMeta {
    name: String,
    covers: String,
    contract: String,
}

#[derive(Deserialize, Debug, Clone)]
struct SeriesFile {
    format: u32,
    level: u64,
    min_crewdeck: String,
    max_fuzz: u8,
    tested: Vec<Tested>,
    patches: Vec<PatchMeta>,
}

#[derive(Debug, Clone)]
pub struct SeriesPatch {
    pub name: String,
    pub covers: String,
    pub contract: String,
    pub bytes: Vec<u8>,
    pub sha256: String,
}

/// Una serie ordenada de parches con su nivel (`cd<N>`).
#[derive(Debug, Clone)]
pub struct Series {
    /// El `N` de `<versión de Mole>+cd<N>`: sube cuando cambia algún parche sin cambiar Mole.
    pub level: u64,
    pub min_crewdeck: String,
    pub max_fuzz: u8,
    /// Versiones de Mole contra las que se probó (tag y commit).
    pub tested: Vec<Tested>,
    pub patches: Vec<SeriesPatch>,
}

impl Series {
    /// La serie de macOS embebida al compilar.
    pub fn embedded() -> Series {
        let files: [(&str, &[u8]); 2] = [
            ("0001-no-self-update.patch", P0001),
            ("0002-json-events.patch", P0002),
        ];
        Series::from_json(SERIES_JSON, |n| {
            files.iter().find(|(f, _)| *f == n).map(|(_, b)| b.to_vec())
        })
        .expect("patches/macos/series.json no es válido (lo comprueba un test)")
    }

    /// `files` devuelve el contenido del parche de ese nombre.
    pub fn from_json(json: &str, files: impl Fn(&str) -> Option<Vec<u8>>) -> Result<Series, Error> {
        let bad = |m: String| Error::Internal(format!("serie de parches: {m}"));
        let f: SeriesFile = serde_json::from_str(json).map_err(|e| bad(e.to_string()))?;
        if f.format != 1 || f.level == 0 || f.patches.is_empty() {
            return Err(bad("format, level o patches no válidos".to_string()));
        }
        let mut patches = Vec::new();
        for m in f.patches {
            let bytes = files(&m.name).ok_or_else(|| bad(format!("falta {}", m.name)))?;
            if !super::util::safe_name(&m.name) {
                return Err(bad(format!("nombre no seguro: {}", m.name)));
            }
            patches.push(SeriesPatch {
                sha256: sha256_hex(&bytes),
                name: m.name,
                covers: m.covers,
                contract: m.contract,
                bytes,
            });
        }
        Ok(Series {
            level: f.level,
            min_crewdeck: f.min_crewdeck,
            max_fuzz: f.max_fuzz,
            tested: f.tested,
            patches,
        })
    }

    /// El commit con el que se probó este tag, si lo conocemos.
    pub fn tested_commit(&self, tag: &str) -> Option<&str> {
        self.tested
            .iter()
            .find(|t| t.tag == tag)
            .map(|t| t.commit.as_str())
    }
}

fn tail(s: &str, max: usize) -> String {
    let s = s.trim();
    let start = s.len().saturating_sub(max);
    let start = (start..s.len())
        .find(|i| s.is_char_boundary(*i))
        .unwrap_or(s.len());
    s[start..].to_string()
}

/// Aplica la serie en orden sobre `tree` (raíz del código de Mole). Al primer fallo devuelve
/// `core_incompatible` con el parche y la versión; `tree` queda a medias y debe tirarse.
pub fn apply(series: &Series, tree: &Path, mole_version: &str) -> Result<(), Error> {
    let scratch = tree.join(".crewdeck-patch.tmp");
    for p in &series.patches {
        std::fs::write(&scratch, &p.bytes)
            .map_err(|e| Error::Internal(format!("{}: {e}", scratch.display())))?;
        let out = Command::new("patch")
            .current_dir(tree)
            .args(["-p1", "-N", "-f", "--no-backup-if-mismatch"])
            .arg(format!("-F{}", series.max_fuzz))
            .arg("-i")
            .arg(".crewdeck-patch.tmp")
            .stdin(Stdio::null())
            .output()
            .map_err(|e| {
                Error::CoreIncompatible(format!(
                    "no se pudo ejecutar `patch` ({e}): hace falta para parchear Mole"
                ))
            })?;
        if !out.status.success() {
            let text = format!(
                "{}{}",
                String::from_utf8_lossy(&out.stdout),
                String::from_utf8_lossy(&out.stderr)
            );
            // De la salida de `patch` solo interesan los fallos, no la lista de ficheros.
            let joined = text
                .lines()
                .filter(|l| !l.starts_with("patching file"))
                .collect::<Vec<_>>()
                .join("; ");
            let text = if joined.is_empty() { text } else { joined };
            return Err(Error::CoreIncompatible(format!(
                "el parche {} ({}) no aplica limpio contra Mole {mole_version}: {}. No se ha instalado nada; sigue la versión anterior. Mantenedor: scripts/update-mole.sh patches V{mole_version} muestra el conflicto para regenerar el parche",
                p.name,
                p.covers,
                tail(&text, 600)
            )));
        }
    }
    let _ = std::fs::remove_file(&scratch);
    Ok(())
}
