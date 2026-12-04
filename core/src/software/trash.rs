//! Mover a la Papelera por `rename` (reversible, nunca `rm`) y firma de cancelación.

use std::ffi::OsString;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicI32, Ordering};

#[derive(Debug)]
pub enum MoveError {
    /// EACCES/EPERM: la carpeta de origen o la Papelera no dejan mover sin más permisos.
    Permission(String),
    /// EXDEV: otro volumen; la Papelera de `~` no puede recibirlo con `rename`.
    OtherVolume,
    Missing,
    Other(String),
}

impl MoveError {
    pub fn reason(&self) -> String {
        match self {
            MoveError::Permission(m) => format!(
                "sin permiso para moverlo a la Papelera ({m}); puede necesitar administrador o Acceso total al disco"
            ),
            MoveError::OtherVolume => {
                "está en otro volumen: no se puede mover a tu Papelera sin Finder".to_string()
            }
            MoveError::Missing => "ya no existe".to_string(),
            MoveError::Other(m) => m.clone(),
        }
    }
}

fn map(e: io::Error) -> MoveError {
    match e.kind() {
        io::ErrorKind::PermissionDenied => MoveError::Permission(e.to_string()),
        io::ErrorKind::NotFound => MoveError::Missing,
        _ if e.raw_os_error() == Some(libc::EXDEV) => MoveError::OtherVolume,
        _ if e.raw_os_error() == Some(libc::EPERM) => MoveError::Permission(e.to_string()),
        _ => MoveError::Other(e.to_string()),
    }
}

/// Nombre libre dentro de la Papelera: el mismo si no existe; si no, `nombre <n>.ext`.
fn free_name(dir: &Path, name: &OsString) -> PathBuf {
    let first = dir.join(name);
    if std::fs::symlink_metadata(&first).is_err() {
        return first;
    }
    let p = Path::new(name);
    let stem = p.file_stem().unwrap_or(name).to_string_lossy().into_owned();
    let ext = p.extension().map(|e| e.to_string_lossy().into_owned());
    for n in 2u32.. {
        let cand = match &ext {
            Some(e) => format!("{stem} {n}.{e}"),
            None => format!("{stem} {n}"),
        };
        let path = dir.join(cand);
        if std::fs::symlink_metadata(&path).is_err() {
            return path;
        }
    }
    unreachable!("u32 agotado")
}

/// Mueve `src` (sin seguir enlaces: un enlace se mueve él mismo) a `trash` y devuelve la ruta
/// final, para poder deshacerlo.
pub fn move_to_trash(src: &Path, trash: &Path) -> Result<PathBuf, MoveError> {
    let name = src
        .file_name()
        .ok_or_else(|| MoveError::Other("ruta sin nombre".to_string()))?
        .to_os_string();
    if std::fs::symlink_metadata(src).is_err() {
        return Err(MoveError::Missing);
    }
    if !trash.exists() {
        std::fs::create_dir_all(trash).map_err(map)?;
    }
    let dest = free_name(trash, &name);
    std::fs::rename(src, &dest).map_err(map)?;
    Ok(dest)
}

static SIGNAL: AtomicI32 = AtomicI32::new(0);

const HANDLER: extern "C" fn(libc::c_int) = on_signal;

extern "C" fn on_signal(sig: libc::c_int) {
    SIGNAL.store(sig, Ordering::SeqCst);
}

/// Instala SIGTERM/SIGINT como petición de parada: la operación termina el ítem en curso (cada
/// `rename` es atómico) y no empieza otro. Código de salida: 128 + señal (143 o 130).
pub fn install_cancel_handlers() {
    // SAFETY: el manejador solo hace un store atómico (async-signal-safe).
    unsafe {
        libc::signal(libc::SIGTERM, HANDLER as libc::sighandler_t);
        libc::signal(libc::SIGINT, HANDLER as libc::sighandler_t);
    }
}

pub fn cancel_requested() -> Option<i32> {
    match SIGNAL.load(Ordering::SeqCst) {
        0 => None,
        s => Some(128 + s),
    }
}
