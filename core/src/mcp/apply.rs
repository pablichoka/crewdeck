//! Herramientas destructivas: vistas previas con caducidad, candado de un solo `apply` y registro
//! de auditoría local. Nada de esto se usa si `[mcp] allow_apply` no está activado.

use crate::config::data_dir;
use crate::error::Error;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::io::AsRawFd;
use std::path::PathBuf;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

pub const PREVIEW_TTL: Duration = Duration::from_secs(30 * 60);
/// Texto literal que el agente debe devolver en `confirm`.
pub const CONFIRM_TEXT: &str = "APLICAR";
const MAX_PREVIEWS: usize = 32;

#[derive(Debug, PartialEq, Eq)]
pub enum Reject {
    Unknown,
    WrongCommand,
    Expired,
    Used,
}

impl Reject {
    pub fn reason(&self) -> &'static str {
        match self {
            Reject::Unknown => {
                "preview_id desconocido: pide antes la vista previa con el mismo comando"
            }
            Reject::WrongCommand => "el preview_id es de la vista previa de otro comando",
            Reject::Expired => {
                "la vista previa caducó (30 minutos): pide una nueva y enséñasela al usuario"
            }
            Reject::Used => "ese preview_id ya se aplicó: pide una vista previa nueva",
        }
    }
}

struct Preview {
    command: &'static str,
    at: Instant,
    used: bool,
}

#[derive(Default)]
pub struct Previews {
    map: HashMap<String, Preview>,
}

fn random_id() -> Result<String, Error> {
    let mut b = [0u8; 16];
    std::fs::File::open("/dev/urandom")
        .and_then(|mut f| f.read_exact(&mut b))
        .map_err(|e| Error::Internal(format!("no se pudo generar un preview_id: {e}")))?;
    Ok(format!(
        "pv_{}",
        b.iter().map(|x| format!("{x:02x}")).collect::<String>()
    ))
}

impl Previews {
    /// Registra una vista previa de `command` (`clean` u `optimize`) y devuelve su id.
    pub fn issue(&mut self, command: &'static str, now: Instant) -> Result<String, Error> {
        self.map
            .retain(|_, p| now.saturating_duration_since(p.at) < PREVIEW_TTL);
        if self.map.len() >= MAX_PREVIEWS {
            if let Some(oldest) = self
                .map
                .iter()
                .min_by_key(|(_, p)| p.at)
                .map(|(k, _)| k.clone())
            {
                self.map.remove(&oldest);
            }
        }
        let id = random_id()?;
        self.map.insert(
            id.clone(),
            Preview {
                command,
                at: now,
                used: false,
            },
        );
        Ok(id)
    }

    /// Comprueba y gasta el id: una vista previa vale para un único `apply`, haya salido bien o no.
    pub fn consume(&mut self, id: &str, command: &'static str, now: Instant) -> Result<(), Reject> {
        let p = self.map.get_mut(id).ok_or(Reject::Unknown)?;
        if p.command != command {
            return Err(Reject::WrongCommand);
        }
        if p.used {
            return Err(Reject::Used);
        }
        if now.saturating_duration_since(p.at) >= PREVIEW_TTL {
            return Err(Reject::Expired);
        }
        p.used = true;
        Ok(())
    }
}

fn data() -> Result<PathBuf, Error> {
    let d = data_dir().ok_or_else(|| {
        Error::Internal("no se puede ubicar <datos>: define HOME o XDG_DATA_HOME".to_string())
    })?;
    std::fs::create_dir_all(&d).map_err(|e| Error::Internal(format!("{}: {e}", d.display())))?;
    Ok(d)
}

/// Candado entre procesos (varios agentes lanzan cada uno su `crewdeck mcp`): `flock` sobre
/// `<datos>/mcp-apply.lock`, que el sistema libera aunque el proceso muera.
pub struct ApplyLock(#[allow(dead_code)] std::fs::File);

impl ApplyLock {
    pub fn acquire() -> Result<ApplyLock, Error> {
        let path = data()?.join("mcp-apply.lock");
        let f = std::fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .mode(0o600)
            .open(&path)
            .map_err(|e| Error::Internal(format!("{}: {e}", path.display())))?;
        // SAFETY: flock sobre un descriptor abierto que vive lo que la guarda.
        let r = unsafe { libc::flock(f.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
        if r != 0 {
            return Err(Error::BackendFailed(
                "otro apply de Crewdeck está en curso: espera a que termine".to_string(),
            ));
        }
        Ok(ApplyLock(f))
    }
}

/// Añade una línea JSON a `<datos>/mcp-audit.log` (modo 0600). Solo lleva fechas, la
/// herramienta, el id de vista previa, el resultado y recuentos: ni rutas ni contenido.
pub fn audit(
    event: &str,
    tool: &str,
    preview_id: Option<&str>,
    detail: Value,
) -> Result<(), Error> {
    let path = data()?.join("mcp-audit.log");
    let ts = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs());
    let line = json!({
        "ts": ts,
        "pid": std::process::id(),
        "event": event,
        "tool": tool,
        "preview_id": preview_id,
        "detail": detail,
    });
    let mut f = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(&path)
        .map_err(|e| Error::Internal(format!("{}: {e}", path.display())))?;
    writeln!(f, "{line}").map_err(|e| Error::Internal(format!("{}: {e}", path.display())))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preview_is_single_use_command_bound_and_expires() {
        let mut p = Previews::default();
        let t0 = Instant::now();
        let id = p.issue("clean", t0).unwrap();
        assert!(id.starts_with("pv_") && id.len() == 35);
        assert_eq!(p.consume("pv_nope", "clean", t0), Err(Reject::Unknown));
        assert_eq!(p.consume(&id, "optimize", t0), Err(Reject::WrongCommand));
        assert_eq!(
            p.consume(&id, "clean", t0 + Duration::from_secs(60)),
            Ok(())
        );
        assert_eq!(
            p.consume(&id, "clean", t0 + Duration::from_secs(61)),
            Err(Reject::Used)
        );

        let old = p.issue("optimize", t0).unwrap();
        assert_eq!(
            p.consume(&old, "optimize", t0 + PREVIEW_TTL),
            Err(Reject::Expired)
        );
        let fresh = p.issue("optimize", t0).unwrap();
        assert_eq!(
            p.consume(
                &fresh,
                "optimize",
                t0 + PREVIEW_TTL - Duration::from_secs(1)
            ),
            Ok(())
        );
    }

    #[test]
    fn previews_are_bounded() {
        let mut p = Previews::default();
        let t0 = Instant::now();
        for i in 0..(MAX_PREVIEWS + 10) {
            p.issue("clean", t0 + Duration::from_millis(i as u64))
                .unwrap();
        }
        assert_eq!(p.map.len(), MAX_PREVIEWS);
    }
}
