//! `manifest.json` de un paquete (12.3) y las reglas de compatibilidad con este `crewdeck`.

use super::util::{is_sha256, safe_name, safe_rel_path};
use crate::contract::Platform;
use crate::error::Error;
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

/// Único `format` que entiende esta versión.
pub const FORMAT: u32 = 1;

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct MoleInfo {
    pub upstream: String,
    pub version: String,
    #[serde(rename = "ref")]
    pub git_ref: String,
    pub commit: String,
    pub tagged: bool,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Patch {
    pub name: String,
    pub sha256: String,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct SchemaCompat {
    pub min: u32,
    pub max: Option<u32>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Archive {
    pub name: String,
    pub sha256: String,
    pub size: u64,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct FileEntry {
    pub path: String,
    pub sha256: String,
    /// `"644"` o `"755"`.
    pub mode: String,
}

impl FileEntry {
    pub fn mode_bits(&self) -> u32 {
        u32::from_str_radix(&self.mode, 8).unwrap_or(0)
    }
}

/// Una pieza bajada de la release oficial y comprobada contra su `SHA256SUMS`.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct UpstreamAsset {
    pub name: String,
    pub sha256: String,
    pub size: u64,
    /// `true` si su SHA256 figura en el `SHA256SUMS` de la release (los binarios); el zip del
    /// código fuente no figura y solo se registra.
    pub listed: bool,
}

/// De dónde sale un árbol construido en esta máquina a partir de la release oficial de Mole.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct UpstreamInfo {
    /// `github:tw93/Mole`.
    pub source: String,
    pub tag: String,
    /// El `N` de `<versión>+cd<N>` (nivel de la serie de parches aplicada).
    pub patch_level: u64,
    /// Versión de Crewdeck que parcheó y probó el árbol.
    pub patched_by: String,
    pub assets: Vec<UpstreamAsset>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Manifest {
    pub format: u32,
    pub name: String,
    pub version: String,
    pub os: String,
    pub arch: String,
    pub mole: MoleInfo,
    pub build_rev: u64,
    pub patches: Vec<Patch>,
    pub schema_compat: SchemaCompat,
    pub min_crewdeck: String,
    pub archive: Archive,
    pub root: String,
    pub entrypoint: String,
    pub files: Vec<FileEntry>,
    #[serde(default)]
    pub built_at: String,
    /// Solo en árboles hechos desde la release oficial (U1); los paquetes propios no lo llevan.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub upstream: Option<UpstreamInfo>,
}

#[derive(Deserialize, Debug)]
pub struct IndexPackage {
    pub arch: String,
    pub manifest: String,
}

/// `index.json` (12.4): qué hay en una ubicación de origen.
#[derive(Deserialize, Debug)]
pub struct Index {
    pub format: u32,
    pub os: String,
    pub version: String,
    pub packages: Vec<IndexPackage>,
}

impl Index {
    pub fn parse(bytes: &[u8]) -> Result<Index, Error> {
        let i: Index = serde_json::from_slice(bytes)
            .map_err(|e| Error::CoreIntegrityFailed(format!("index.json inválido: {e}")))?;
        if i.format != FORMAT {
            return Err(Error::CoreIncompatible(format!(
                "index.json usa `format` {}: actualiza crewdeck con install.sh",
                i.format
            )));
        }
        if !safe_name(&i.version) || i.packages.iter().any(|p| !safe_name(&p.manifest)) {
            return Err(Error::CoreIntegrityFailed(
                "index.json: nombres no válidos".to_string(),
            ));
        }
        Ok(i)
    }

    /// Nombre del manifiesto del paquete de esta máquina.
    pub fn manifest_for(&self, platform: &Platform) -> Result<&str, Error> {
        if self.os != platform.os {
            return Err(Error::CorePackageNotFound(format!(
                "el origen es para {} y esta máquina es {}",
                self.os, platform.os
            )));
        }
        self.packages
            .iter()
            .find(|p| p.arch == platform.arch)
            .map(|p| p.manifest.as_str())
            .ok_or_else(|| {
                Error::CorePackageNotFound(format!(
                    "el origen no tiene paquete para {}-{}",
                    platform.os, platform.arch
                ))
            })
    }
}

fn bad(msg: impl std::fmt::Display) -> Error {
    Error::CoreIntegrityFailed(format!("manifest inválido: {msg}"))
}

/// `x.y.z` (los trozos que no son números cuentan como 0; faltan = 0).
fn semver(s: &str) -> Vec<u64> {
    let core = s.split(['-', '+']).next().unwrap_or("");
    let mut v: Vec<u64> = core.split('.').map(|p| p.parse().unwrap_or(0)).collect();
    v.resize(v.len().max(3), 0);
    v
}

/// `a >= b` como versiones `x.y.z`.
pub fn semver_ge(a: &str, b: &str) -> bool {
    semver(a) >= semver(b)
}

/// Orden de versiones (12.4): versión de Mole, luego con tag antes que sin tag, luego
/// `build_rev` y por último `built_at`.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct VersionKey {
    mole: Vec<u64>,
    untagged: bool,
    build_rev: u64,
    built_at: String,
}

impl VersionKey {
    /// Desde la cadena de versión de paquete (`0.8.0-cd1`, `0.8.0-g5727040-cd1`), p. ej. la del
    /// tag `core-<os>-<ver>` de una release, donde aún no hay manifiesto.
    pub fn from_version(v: &str) -> VersionKey {
        let (rest, rev) = match v.rsplit_once("-cd") {
            Some((r, n)) => (r, n.parse().unwrap_or(0)),
            None => (v, 0),
        };
        let (mole, untagged) = match rest.split_once("-g") {
            Some((m, _)) => (m, true),
            None => (rest, false),
        };
        VersionKey {
            mole: semver(mole),
            untagged,
            build_rev: rev,
            built_at: String::new(),
        }
    }
}

impl Manifest {
    /// Parsea y valida. Un `format` distinto de 1 es `core_incompatible`; el resto de defectos
    /// del contenido, `core_integrity_failed`.
    pub fn parse(bytes: &[u8]) -> Result<Manifest, Error> {
        let value: serde_json::Value = serde_json::from_slice(bytes).map_err(bad)?;
        let format = value.get("format").and_then(|f| f.as_u64());
        if format != Some(u64::from(FORMAT)) {
            return Err(Error::CoreIncompatible(format!(
                "el paquete usa `format` {}, esta versión de crewdeck solo entiende {FORMAT}: actualiza crewdeck con install.sh",
                format.map_or("desconocido".to_string(), |f| f.to_string())
            )));
        }
        let m: Manifest = serde_json::from_value(value).map_err(bad)?;
        m.validate()?;
        Ok(m)
    }

    fn validate(&self) -> Result<(), Error> {
        if self.name != "mole" {
            return Err(bad(format!("name `{}`", self.name)));
        }
        for (what, v) in [
            ("version", &self.version),
            ("root", &self.root),
            ("archive.name", &self.archive.name),
        ] {
            if !safe_name(v) {
                return Err(bad(format!("{what} `{v}` no es un nombre seguro")));
            }
        }
        if !is_sha256(&self.archive.sha256) {
            return Err(bad("archive.sha256"));
        }
        if !safe_rel_path(&self.entrypoint) {
            return Err(bad("entrypoint"));
        }
        let mut seen = HashSet::new();
        for f in &self.files {
            if !safe_rel_path(&f.path)
                || f.path == super::INSTALLED_FILE
                || !is_sha256(&f.sha256)
                || !matches!(f.mode.as_str(), "644" | "755")
                || !seen.insert(f.path.as_str())
            {
                return Err(bad(format!("entrada de files `{}`", f.path)));
            }
        }
        if !seen.contains(self.entrypoint.as_str()) {
            return Err(bad("el entrypoint no está en files"));
        }
        Ok(())
    }

    pub fn key(&self) -> VersionKey {
        VersionKey {
            mole: semver(&self.mole.version),
            untagged: !self.mole.tagged,
            build_rev: self.build_rev,
            built_at: self.built_at.clone(),
        }
    }

    /// SO y arquitectura, `schema_compat` y `min_crewdeck` (paso 2 de 12.8). `schema` es el
    /// `SCHEMA_VERSION` de este `crewdeck` y `crewdeck` su versión.
    pub fn check_compat(
        &self,
        platform: &Platform,
        schema: u32,
        crewdeck: &str,
    ) -> Result<(), Error> {
        if self.os != platform.os || self.arch != platform.arch {
            return Err(Error::CoreIncompatible(format!(
                "el paquete es para {}-{} y esta máquina es {}-{}",
                self.os, self.arch, platform.os, platform.arch
            )));
        }
        if schema < self.schema_compat.min {
            return Err(Error::CoreIncompatible(format!(
                "este paquete necesita el contrato {} y este crewdeck habla el {schema}: actualiza crewdeck con install.sh",
                self.schema_compat.min
            )));
        }
        if self.schema_compat.max.is_some_and(|max| schema > max) {
            return Err(Error::CoreIncompatible(format!(
                "este paquete solo vale hasta el contrato {} y este crewdeck habla el {schema}",
                self.schema_compat.max.unwrap_or_default()
            )));
        }
        if semver(crewdeck) < semver(&self.min_crewdeck) {
            return Err(Error::CoreIncompatible(format!(
                "este paquete necesita crewdeck >= {} y esta es la {crewdeck}: actualiza crewdeck con install.sh",
                self.min_crewdeck
            )));
        }
        Ok(())
    }

    /// Parches sin los que el paquete no bloquea sudo ni `mo update` (P-08 b, P-18).
    pub fn required_patches(&self) -> &'static [&'static str] {
        match self.os.as_str() {
            "macos" => &["0001-no-self-update.patch"],
            _ => &["0001-no-sudo.patch"],
        }
    }

    pub fn check_patches(&self) -> Result<(), Error> {
        for need in self.required_patches() {
            if !self.patches.iter().any(|p| p.name == *need) {
                return Err(Error::CoreIntegrityFailed(format!(
                    "al paquete {} le falta el parche obligatorio {need}",
                    self.version
                )));
            }
        }
        Ok(())
    }
}
