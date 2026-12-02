//! Verificación (12.6): firma minisign del `SHA256SUMS`, SHA256 de cada pieza antes de
//! interpretarla y SHA256 de cada fichero del árbol desplegado.

use super::manifest::Manifest;
use super::util::{is_sha256, safe_name, sha256_file, sha256_hex};
use crate::error::Error;
use std::collections::{BTreeMap, BTreeSet};
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

fn fail(msg: impl Into<String>) -> Error {
    Error::CoreIntegrityFailed(msg.into())
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Signature {
    Verified,
    Unsigned,
}

impl Signature {
    pub fn as_str(self) -> &'static str {
        match self {
            Signature::Verified => "verified",
            Signature::Unsigned => "unsigned",
        }
    }
}

/// Contenido de `SHA256SUMS` (formato `sha256sum`): nombre → SHA256.
#[derive(Debug, Clone)]
pub struct Sums(BTreeMap<String, String>);

impl Sums {
    pub fn parse(bytes: &[u8]) -> Result<Sums, Error> {
        let text = std::str::from_utf8(bytes).map_err(|_| fail("SHA256SUMS no es UTF-8"))?;
        let mut map = BTreeMap::new();
        for line in text.lines().filter(|l| !l.trim().is_empty()) {
            let (hash, name) = line
                .split_once(' ')
                .ok_or_else(|| fail(format!("línea de SHA256SUMS ilegible: {line}")))?;
            let name = name.strip_prefix([' ', '*']).unwrap_or(name);
            if !is_sha256(hash)
                || !safe_name(name)
                || map.insert(name.to_string(), hash.to_string()).is_some()
            {
                return Err(fail(format!("línea de SHA256SUMS no válida: {line}")));
            }
        }
        if map.is_empty() {
            return Err(fail("SHA256SUMS está vacío"));
        }
        Ok(Sums(map))
    }

    pub fn get(&self, name: &str) -> Option<&str> {
        self.0.get(name).map(String::as_str)
    }

    /// Comprueba que `name` figura y que su SHA256 es `got`.
    pub fn check(&self, name: &str, got: &str) -> Result<(), Error> {
        match self.get(name) {
            None => Err(fail(format!("{name} no figura en SHA256SUMS"))),
            Some(want) if want == got => Ok(()),
            Some(_) => Err(fail(format!(
                "el SHA256 de {name} no coincide con SHA256SUMS"
            ))),
        }
    }

    pub fn check_bytes(&self, name: &str, data: &[u8]) -> Result<(), Error> {
        self.check(name, &sha256_hex(data))
    }
}

/// Paso 2 de 12.6. Con clave pública embebida la firma es obligatoria; sin ella se acepta sin
/// firma y el resultado lo dice.
pub fn verify_signature(
    sums: &[u8],
    sig: Option<&[u8]>,
    pubkey: Option<&str>,
) -> Result<Signature, Error> {
    let Some(pubkey) = pubkey else {
        return Ok(Signature::Unsigned);
    };
    let pk = minisign_verify::PublicKey::from_base64(pubkey)
        .map_err(|e| fail(format!("la clave pública embebida no es válida: {e}")))?;
    let sig = sig.ok_or_else(|| fail("falta SHA256SUMS.minisig y este crewdeck exige firma"))?;
    let sig = std::str::from_utf8(sig)
        .ok()
        .and_then(|s| minisign_verify::Signature::decode(s).ok())
        .ok_or_else(|| fail("SHA256SUMS.minisig no es una firma minisign legible"))?;
    pk.verify(sums, &sig, false)
        .map_err(|_| fail("la firma de SHA256SUMS no es válida para la clave de este crewdeck"))?;
    Ok(Signature::Verified)
}

fn collect(dir: &Path, rel: &str, out: &mut BTreeSet<String>) -> Result<(), Error> {
    let rd = std::fs::read_dir(dir).map_err(|e| fail(format!("{}: {e}", dir.display())))?;
    for entry in rd {
        let entry = entry.map_err(|e| fail(format!("{}: {e}", dir.display())))?;
        let name = entry
            .file_name()
            .into_string()
            .map_err(|_| fail(format!("nombre no UTF-8 en {}", dir.display())))?;
        let path = if rel.is_empty() {
            name
        } else {
            format!("{rel}/{name}")
        };
        let ty = entry
            .file_type()
            .map_err(|e| fail(format!("{path}: {e}")))?;
        if ty.is_dir() {
            collect(&entry.path(), &path, out)?;
        } else if ty.is_file() {
            out.insert(path);
        } else {
            return Err(fail(format!("{path}: no es un fichero ni un directorio")));
        }
    }
    Ok(())
}

/// Paso 4 de 12.6: el SHA256 y el modo de cada fichero de `root` contra `manifest.files`;
/// ficheros de más o de menos son un error. Devuelve cuántos verificó. `.crewdeck-manifest.json`
/// lo añade `crewdeck` y no cuenta.
pub fn verify_tree(root: &Path, manifest: &Manifest) -> Result<usize, Error> {
    let mut found = BTreeSet::new();
    collect(root, "", &mut found)?;
    found.remove(super::INSTALLED_FILE);
    let wanted: BTreeSet<&str> = manifest.files.iter().map(|f| f.path.as_str()).collect();
    let missing: Vec<&str> = wanted
        .iter()
        .filter(|p| !found.contains(**p))
        .copied()
        .collect();
    let extra: Vec<&String> = found
        .iter()
        .filter(|p| !wanted.contains(p.as_str()))
        .collect();
    if let Some(first) = missing.first() {
        return Err(fail(format!(
            "faltan {} ficheros del paquete (p. ej. {first})",
            missing.len()
        )));
    }
    if let Some(first) = extra.first() {
        return Err(fail(format!(
            "sobran {} ficheros que no son del paquete (p. ej. {first})",
            extra.len()
        )));
    }
    for f in &manifest.files {
        let path = root.join(&f.path);
        let (sha, _) = sha256_file(&path).map_err(|e| fail(format!("{}: {e}", f.path)))?;
        if sha != f.sha256 {
            return Err(fail(format!("{} no coincide con el manifiesto", f.path)));
        }
        let mode = std::fs::metadata(&path)
            .map_err(|e| fail(format!("{}: {e}", f.path)))?
            .permissions()
            .mode()
            & 0o7777;
        if mode != f.mode_bits() {
            return Err(fail(format!(
                "{}: permisos {mode:o}, el manifiesto dice {}",
                f.path, f.mode
            )));
        }
    }
    Ok(manifest.files.len())
}
