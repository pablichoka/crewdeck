//! Piezas pequeñas compartidas por `pkg` y `doctor`: SHA256, hora UTC, directorios temporales,
//! nombres seguros y enlaces simbólicos atómicos.

use crate::error::Error;
use sha2::{Digest, Sha256};
use std::ffi::{CString, OsStr};
use std::io::Read;
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::path::{Path, PathBuf};

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn sha256_hex(data: &[u8]) -> String {
    hex(Sha256::digest(data).as_slice())
}

/// SHA256 de un fichero leído por trozos y su tamaño.
pub fn sha256_file(path: &Path) -> std::io::Result<(String, u64)> {
    let mut f = std::fs::File::open(path)?;
    let mut h = Sha256::new();
    let mut buf = [0u8; 64 * 1024];
    let mut n = 0u64;
    loop {
        let r = f.read(&mut buf)?;
        if r == 0 {
            break;
        }
        h.update(&buf[..r]);
        n += r as u64;
    }
    Ok((hex(h.finalize().as_slice()), n))
}

/// `true` si es un SHA256 en hexadecimal minúscula.
pub fn is_sha256(s: &str) -> bool {
    s.len() == 64 && s.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

/// Nombre que puede ser un componente de ruta sin sorpresas: `[A-Za-z0-9._-]`, no empieza por
/// punto. Vale para versiones, nombres de archivo y la raíz del árbol.
pub fn safe_name(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 128
        && !s.starts_with('.')
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

/// Ruta relativa de `files` o de un archivo: solo componentes normales.
pub fn safe_rel_path(s: &str) -> bool {
    !s.is_empty()
        && !s.starts_with('/')
        && s.split('/')
            .all(|c| !c.is_empty() && c != "." && c != ".." && !c.contains('\0'))
}

/// `2026-12-01T10:05:00Z` desde segundos Unix (algoritmo de días civiles de H. Hinnant).
pub fn iso8601(epoch: i64) -> String {
    let days = epoch.div_euclid(86_400);
    let secs = epoch.rem_euclid(86_400);
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
        secs / 3600,
        secs % 3600 / 60,
        secs % 60
    )
}

pub fn now_iso() -> String {
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64);
    iso8601(secs)
}

/// Directorio único (`mkdtemp`, modo 0700) que se borra al soltarlo.
pub struct TempDir(PathBuf);

impl TempDir {
    pub fn new_in(parent: &Path, prefix: &str) -> Result<TempDir, Error> {
        let mut template = parent.join(format!("{prefix}XXXXXX")).into_os_string();
        template.push("\0");
        let mut raw = template.into_vec();
        // SAFETY: `raw` es una cadena C terminada en NUL y mutable; mkdtemp solo reescribe las X.
        let p = unsafe { libc::mkdtemp(raw.as_mut_ptr().cast()) };
        if p.is_null() {
            return Err(Error::Internal(format!(
                "no se pudo crear un directorio temporal en {}: {}",
                parent.display(),
                std::io::Error::last_os_error()
            )));
        }
        raw.pop();
        Ok(TempDir(PathBuf::from(std::ffi::OsString::from_vec(raw))))
    }

    pub fn path(&self) -> &Path {
        &self.0
    }

    /// Evita el borrado al soltarlo (para entregar el directorio a quien lo renombra).
    pub fn keep(self) -> PathBuf {
        let p = self.0.clone();
        std::mem::forget(self);
        p
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Crea o reemplaza `link` apuntando a `target` con un enlace temporal y `rename`: quien lea
/// `link` ve el destino viejo o el nuevo, nunca nada a medias.
pub fn set_symlink(link: &Path, target: &str) -> std::io::Result<()> {
    let name = link.file_name().unwrap_or(OsStr::new("link"));
    let mut tmp_name = std::ffi::OsString::from(".");
    tmp_name.push(name);
    tmp_name.push(format!(".{}.tmp", std::process::id()));
    let tmp = link.with_file_name(tmp_name);
    let _ = std::fs::remove_file(&tmp);
    std::os::unix::fs::symlink(target, &tmp)?;
    std::fs::rename(&tmp, link).inspect_err(|_| {
        let _ = std::fs::remove_file(&tmp);
    })
}

/// Un directorio de `datos` no puede llevar NUL; `CString` lo comprueba para `flock`.
pub fn cstring(p: &Path) -> Result<CString, Error> {
    CString::new(p.as_os_str().as_bytes())
        .map_err(|_| Error::Internal(format!("ruta con NUL: {}", p.display())))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn iso8601_known_dates() {
        assert_eq!(iso8601(0), "1970-01-01T00:00:00Z");
        assert_eq!(iso8601(1_796_222_163), "2026-12-02T14:36:03Z");
        assert_eq!(iso8601(951_782_400), "2000-02-29T00:00:00Z");
    }

    #[test]
    fn names() {
        assert!(safe_name("0.8.0-g5727040-cd1"));
        assert!(!safe_name(".."));
        assert!(!safe_name("a/b"));
        assert!(!safe_name(".hidden"));
        assert!(safe_rel_path("bin/status-go"));
        assert!(!safe_rel_path("../x") && !safe_rel_path("/x") && !safe_rel_path("a//b"));
    }
}
