//! El `sudo` falso de P-08 (a): `<datos>/libexec/nosudo/sudo`. Va delante en el `PATH` de toda
//! ejecución de `mo`, así que cualquier `sudo` de Mole falla en vez de escalar.

use crate::error::Error;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

/// Contenido exacto del script. `printf` y no `echo`: `echo` interpreta opciones y escapes.
pub const SHIM: &str = "#!/bin/sh\nprintf 'crewdeck: sudo bloqueado\\n' >&2\nexit 1\n";

const MODE: u32 = 0o755;

/// Directorio que va delante en el `PATH` (el `shim_dir` de `mole_command`).
pub fn dir(datos: &Path) -> PathBuf {
    datos.join("libexec").join("nosudo")
}

pub fn path(datos: &Path) -> PathBuf {
    dir(datos).join("sudo")
}

/// `true` si el script existe, es un fichero normal, ejecutable y con el contenido esperado.
/// Solo lectura: es la comprobación de `doctor` y de `ensure`.
pub fn is_intact(datos: &Path) -> bool {
    let p = path(datos);
    match fs::symlink_metadata(&p) {
        Ok(m) if m.is_file() && m.mode() & 0o777 == MODE => {
            fs::read(&p).is_ok_and(|c| c == SHIM.as_bytes())
        }
        _ => false,
    }
}

/// Escribe o repara el `sudo` falso y devuelve su directorio. Idempotente: si ya está bien no
/// toca nada. La escritura es un temporal más `rename`, así que un `mo` en marcha nunca ve un
/// script a medias.
pub fn ensure(datos: &Path) -> Result<PathBuf, Error> {
    let dir = dir(datos);
    if is_intact(datos) {
        return Ok(dir);
    }
    let fail = |what: &str, e: std::io::Error| {
        Error::Internal(format!("sudo falso de crewdeck ({what}): {e}"))
    };
    fs::create_dir_all(&dir).map_err(|e| fail("crear el directorio", e))?;
    let tmp = dir.join(format!(".sudo.{}", std::process::id()));
    let _ = fs::remove_file(&tmp);
    let write = || -> std::io::Result<()> {
        let mut f = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(MODE)
            .open(&tmp)?;
        f.write_all(SHIM.as_bytes())?;
        f.sync_all()?;
        // El umask puede haber quitado bits al crearlo.
        fs::set_permissions(&tmp, fs::Permissions::from_mode(MODE))?;
        fs::rename(&tmp, dir.join("sudo"))
    };
    write().map_err(|e| {
        let _ = fs::remove_file(&tmp);
        fail("escribir", e)
    })?;
    Ok(dir)
}
