//! Lo que el proceso puede leer: carpetas que `mo analyze` no pudo abrir (con su motivo) y la sonda
//! del Acceso Completo al Disco. Solo abre directorios y mira metadatos; no lee contenido.

use crate::contract::{Unread, UnreadReason};
use std::fs::File;
use std::io::ErrorKind;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

/// Tiempo máximo para localizar carpetas ilegibles tras un análisis parcial.
pub const PROBE_BUDGET: Duration = Duration::from_secs(60);
/// Tope de carpetas listadas: más no cabe en una pantalla ni aporta.
const MAX_UNREAD: usize = 500;

fn classify(e: &std::io::Error, owner_uid: Option<u32>, euid: u32) -> UnreadReason {
    match e.raw_os_error() {
        // macOS devuelve EPERM para lo que protege TCC (Acceso Completo al Disco).
        Some(libc::EPERM) => UnreadReason::Permission,
        Some(libc::EACCES) => match owner_uid {
            Some(uid) if uid != euid => UnreadReason::OtherUser,
            _ => UnreadReason::Error,
        },
        Some(libc::ENOENT) | Some(libc::ENOTDIR) => UnreadReason::Missing,
        _ if e.kind() == ErrorKind::NotFound => UnreadReason::Missing,
        _ => UnreadReason::Error,
    }
}

/// `read_dir` con reintentos ante `EINTR` (una señal en mitad de la lectura no es una carpeta ilegible; en datos
/// reales salió en dos carpetas de `~/Library`).
fn read_dir_retrying(dir: &Path) -> std::io::Result<std::fs::ReadDir> {
    let mut last = None;
    for _ in 0..3 {
        match std::fs::read_dir(dir) {
            Err(e) if e.raw_os_error() == Some(libc::EINTR) => last = Some(e),
            other => return other,
        }
    }
    Err(last.expect("al menos un intento"))
}

/// Recorre solo directorios bajo `roots` (sin seguir enlaces ni cruzar a otro volumen) y devuelve los
/// que no se pueden abrir. Sigue SIEMPRE tras un fallo. Si se agota `budget`, añade una entrada
/// `error` sobre la carpeta raíz en curso para que el aviso no calle que la lista es incompleta.
pub fn unread_dirs(roots: &[PathBuf], budget: Duration, euid: u32) -> Vec<Unread> {
    let deadline = Instant::now() + budget;
    let mut out = Vec::new();
    'roots: for root in roots {
        let Ok(root_meta) = std::fs::symlink_metadata(root) else {
            out.push(Unread {
                path: root.display().to_string(),
                reason: UnreadReason::Missing,
                detail: Some("la carpeta ya no existe".into()),
            });
            continue;
        };
        let dev = root_meta.dev();
        let mut stack = vec![root.clone()];
        while let Some(dir) = stack.pop() {
            if Instant::now() > deadline || out.len() >= MAX_UNREAD {
                out.push(Unread {
                    path: root.display().to_string(),
                    reason: UnreadReason::Error,
                    detail: Some("la búsqueda de carpetas ilegibles se cortó por tiempo".into()),
                });
                break 'roots;
            }
            match read_dir_retrying(&dir) {
                Err(e) => {
                    let owner = std::fs::symlink_metadata(&dir).ok().map(|m| m.uid());
                    out.push(Unread {
                        path: dir.display().to_string(),
                        reason: classify(&e, owner, euid),
                        detail: Some(e.to_string()),
                    });
                }
                Ok(rd) => {
                    for entry in rd.flatten() {
                        let Ok(ft) = entry.file_type() else { continue };
                        if !ft.is_dir() {
                            continue;
                        }
                        let p = entry.path();
                        if std::fs::symlink_metadata(&p).is_ok_and(|m| m.dev() == dev) {
                            stack.push(p);
                        }
                    }
                }
            }
        }
    }
    out
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiskAccess {
    Granted,
    Denied,
    Unknown,
}

/// Carpetas que protege el Acceso Completo al Disco y que existen en toda cuenta con uso normal.
pub const FDA_CANDIDATES: [&str; 4] = [
    "Library/Safari",
    "Library/Mail",
    "Library/Messages",
    "Library/Application Support/com.apple.TCC",
];

/// Abre (solo en lectura, sin listar) la primera carpeta protegida que exista: si TCC lo permite hay
/// acceso. Si ninguna existe, o el error no es de permisos, no se sabe.
pub fn probe_disk_access(home: &Path) -> DiskAccess {
    for rel in FDA_CANDIDATES {
        match File::open(home.join(rel)) {
            Ok(_) => return DiskAccess::Granted,
            Err(e) => match e.raw_os_error() {
                Some(libc::EPERM) | Some(libc::EACCES) => return DiskAccess::Denied,
                Some(libc::ENOENT) => continue,
                _ => return DiskAccess::Unknown,
            },
        }
    }
    DiskAccess::Unknown
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::{symlink, PermissionsExt};

    fn tmp(tag: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("crewdeck-u4-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        std::fs::create_dir_all(&p).unwrap();
        p
    }

    fn io(code: i32) -> std::io::Error {
        std::io::Error::from_raw_os_error(code)
    }

    #[test]
    fn errno_decides_the_reason() {
        assert_eq!(
            classify(&io(libc::EPERM), Some(1), 1),
            UnreadReason::Permission
        );
        assert_eq!(
            classify(&io(libc::EACCES), Some(0), 501),
            UnreadReason::OtherUser
        );
        assert_eq!(
            classify(&io(libc::EACCES), Some(501), 501),
            UnreadReason::Error
        );
        assert_eq!(
            classify(&io(libc::ENOENT), None, 501),
            UnreadReason::Missing
        );
        assert_eq!(classify(&io(libc::EIO), None, 501), UnreadReason::Error);
    }

    #[test]
    fn the_walk_goes_on_after_an_unreadable_folder() {
        if unsafe { libc::geteuid() } == 0 {
            return; // root lee todo: no hay carpeta ilegible que probar
        }
        let root = tmp("walk");
        let locked = root.join("a/locked");
        std::fs::create_dir_all(&locked).unwrap();
        std::fs::create_dir_all(root.join("b/c/d")).unwrap();
        symlink(root.join("nada"), root.join("roto")).unwrap();
        std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o000)).unwrap();
        let found = unread_dirs(
            std::slice::from_ref(&root),
            Duration::from_secs(10),
            unsafe { libc::geteuid() },
        );
        std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o755)).unwrap();
        assert_eq!(found.len(), 1, "{found:?}");
        assert_eq!(found[0].path, locked.display().to_string());
        // Carpeta propia sin permiso POSIX: no es de otro usuario ni de TCC.
        assert_eq!(found[0].reason, UnreadReason::Error);
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn a_missing_root_is_reported_and_an_exhausted_budget_says_so() {
        let root = tmp("missing");
        let gone = root.join("ya-no-existe");
        let found = unread_dirs(std::slice::from_ref(&gone), Duration::from_secs(5), 1);
        assert_eq!(found[0].reason, UnreadReason::Missing);
        std::fs::create_dir_all(root.join("x")).unwrap();
        let cut = unread_dirs(std::slice::from_ref(&root), Duration::ZERO, 1);
        assert_eq!(cut.last().unwrap().reason, UnreadReason::Error);
        assert!(cut
            .last()
            .unwrap()
            .detail
            .as_deref()
            .unwrap()
            .contains("tiempo"));
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn disk_access_probe_distinguishes_granted_denied_and_unknown() {
        let home = tmp("fda");
        assert_eq!(probe_disk_access(&home), DiskAccess::Unknown);
        let safari = home.join("Library/Safari");
        std::fs::create_dir_all(&safari).unwrap();
        assert_eq!(probe_disk_access(&home), DiskAccess::Granted);
        if unsafe { libc::geteuid() } != 0 {
            std::fs::set_permissions(&safari, std::fs::Permissions::from_mode(0o000)).unwrap();
            assert_eq!(probe_disk_access(&home), DiskAccess::Denied);
            std::fs::set_permissions(&safari, std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        let _ = std::fs::remove_dir_all(&home);
    }
}
