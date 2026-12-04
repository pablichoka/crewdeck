//! «Desinstalar con restos» (solo macOS en la práctica; el código es portable para probarlo en
//! Linux). `leftovers` es de solo lectura; `uninstall` mueve a la Papelera el `.app` y los restos
//! elegidos, siempre dentro de la lista que `leftovers` recalcula en ese momento.
//! Contrato: contracts/v1.md §5.5 y §5.6.

mod leftovers;
mod plist;
mod trash;
mod uninstall;

#[cfg(test)]
mod tests;

pub use leftovers::{leftovers, resolve_app, AppInfo};
pub use trash::{cancel_requested, install_cancel_handlers};
pub use uninstall::{uninstall, uninstall_guarded, CONFIRM_TEXT};

use crate::contract::{ItemStatus, Mode};
use crate::error::Error;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

/// Dónde mirar. En producción son las rutas reales; solo en compilaciones de depuración (las
/// pruebas del CLI) las variables `CREWDECK_TEST_*` y `CREWDECK_TRASH_DIR` las sustituyen.
#[derive(Debug, Clone)]
pub struct Locations {
    pub home: PathBuf,
    /// Carpetas con `.app` (también sus subcarpetas directas, p. ej. `Utilities`).
    pub app_roots: Vec<PathBuf>,
    pub caskrooms: Vec<PathBuf>,
    pub receipts: PathBuf,
    pub trash: PathBuf,
}

impl Locations {
    pub fn system() -> Result<Locations, Error> {
        let home = std::env::var_os("HOME")
            .filter(|h| !h.is_empty())
            .map(PathBuf::from)
            .ok_or_else(|| Error::Usage("HOME no está definido".to_string()))?;
        #[allow(unused_mut)]
        let mut loc = Locations {
            app_roots: vec![PathBuf::from("/Applications"), home.join("Applications")],
            caskrooms: vec![
                PathBuf::from("/opt/homebrew/Caskroom"),
                PathBuf::from("/usr/local/Caskroom"),
            ],
            receipts: PathBuf::from("/var/db/receipts"),
            trash: home.join(".Trash"),
            home,
        };
        #[cfg(debug_assertions)]
        {
            let list = |k: &str| {
                std::env::var_os(k).map(|v| std::env::split_paths(&v).collect::<Vec<_>>())
            };
            if let Some(v) = list("CREWDECK_TEST_APP_ROOTS") {
                loc.app_roots = v;
            }
            if let Some(v) = list("CREWDECK_TEST_CASKROOMS") {
                loc.caskrooms = v;
            }
            if let Some(v) = std::env::var_os("CREWDECK_TEST_RECEIPTS") {
                loc.receipts = PathBuf::from(v);
            }
            if let Some(v) = std::env::var_os("CREWDECK_TRASH_DIR") {
                loc.trash = PathBuf::from(v);
            }
        }
        Ok(loc)
    }

    pub fn library(&self) -> PathBuf {
        self.home.join("Library")
    }
}

/// Qué tan seguro es que un resto sea de esa app.
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Confidence {
    /// Coincide el bundle id completo.
    #[serde(rename = "exacta")]
    Exacta,
    /// Coincide el nombre de la app como nombre exacto de directorio.
    #[serde(rename = "probable")]
    Probable,
    /// Directorio de proveedor que pueden usar otras apps: nunca preseleccionado.
    #[serde(rename = "compartido")]
    Compartido,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Leftover {
    pub path: String,
    pub size_bytes: u64,
    pub category: String,
    pub confidence: Confidence,
    /// `true` para `exacta` y `probable`; `compartido` es siempre `false`.
    pub preselected: bool,
}

/// Algo que existía pero no se ofrece (y por qué): enlace que sale de `~/Library`, carpeta ilegible…
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Excluded {
    pub path: String,
    pub reason: String,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Cask {
    pub token: String,
    pub path: String,
    /// Solo informativo: Crewdeck no lo ejecuta.
    pub uninstall_command: String,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Receipt {
    pub id: String,
    pub path: String,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct AppSummary {
    pub bundle_id: String,
    pub name: String,
    pub path: String,
    pub size_bytes: u64,
    pub running: bool,
}

/// `kind: software_leftovers`.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct LeftoversReport {
    pub app: AppSummary,
    pub leftovers: Vec<Leftover>,
    pub excluded: Vec<Excluded>,
    pub homebrew_cask: Option<Cask>,
    pub receipts: Vec<Receipt>,
    /// Suma de los `preselected`.
    pub preselected_bytes: u64,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Role {
    App,
    Leftover,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct UninstallItem {
    pub path: String,
    pub role: Role,
    pub confidence: Option<Confidence>,
    pub category: Option<String>,
    pub size_bytes: Option<u64>,
    pub status: ItemStatus,
    /// Dónde quedó en la Papelera (solo `done`), para deshacerlo.
    pub trash_path: Option<String>,
    pub detail: Option<String>,
}

/// `kind: software_uninstall`.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct UninstallReport {
    pub mode: Mode,
    pub app: AppSummary,
    /// El `.app` primero, luego los restos en el orden pedido.
    pub items: Vec<UninstallItem>,
    pub freed_bytes: u64,
    pub homebrew_cask: Option<Cask>,
    /// `true` si SIGTERM/SIGINT paró la operación a mitad: `items` es el informe parcial (lo
    /// movido, con `trash_path`; lo demás sigue `pending`).
    #[serde(default)]
    pub cancelled: bool,
    /// Código de salida de la parada (143 o 130); no va en el JSON.
    #[serde(skip)]
    pub cancel_code: Option<i32>,
}

impl UninstallReport {
    /// 143 o 130 si se canceló; si no, 1 si algún ítem falló (resultado parcial) y 0 si no.
    pub fn exit_code(&self) -> i32 {
        self.cancel_code
            .unwrap_or_else(|| i32::from(self.items.iter().any(|i| i.status == ItemStatus::Failed)))
    }
}

/// Tamaño en bytes (suma de `len`) sin seguir enlaces simbólicos.
pub(crate) fn size_of(path: &Path) -> u64 {
    let Ok(m) = std::fs::symlink_metadata(path) else {
        return 0;
    };
    if !m.is_dir() {
        return m.len();
    }
    let mut total = 0;
    let mut stack = vec![path.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let Ok(rd) = std::fs::read_dir(&dir) else {
            continue;
        };
        for e in rd.flatten() {
            let Ok(m) = e.metadata() else { continue };
            if m.is_dir() {
                stack.push(e.path());
            } else {
                total += m.len();
            }
        }
    }
    total
}
