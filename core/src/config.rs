//! `~/.config/crewdeck/config.toml`. Si falta el fichero se usan los valores por defecto.

use crate::error::Error;
use serde::Deserialize;
use std::path::{Path, PathBuf};

#[derive(Deserialize, Debug, Clone, Copy, PartialEq, Eq, Default)]
#[serde(rename_all = "snake_case")]
pub enum Profile {
    #[default]
    Cli,
    Desktop,
    Both,
}

#[derive(Deserialize, Debug, Clone, PartialEq, Eq, Default)]
pub struct Config {
    #[serde(default)]
    pub profile: Profile,
    /// Origen de paquetes de Mole (carpeta, URL o `github:<dueño>/<repo>`).
    #[serde(default)]
    pub core_source: Option<String>,
    /// Ruta de `mo`; la resolución completa (C-20) es del backend.
    #[serde(default)]
    pub mole_path: Option<PathBuf>,
}

fn home() -> Option<PathBuf> {
    std::env::var_os("HOME")
        .filter(|h| !h.is_empty())
        .map(PathBuf::from)
}

fn expand_tilde(p: &Path) -> PathBuf {
    match (p.strip_prefix("~"), home()) {
        (Ok(rest), Some(h)) => h.join(rest),
        _ => p.to_path_buf(),
    }
}

impl Config {
    pub fn default_path() -> Option<PathBuf> {
        home().map(|h| h.join(".config/crewdeck/config.toml"))
    }

    /// `path` = `--config`; sin él, la ruta por defecto. Fichero inexistente = valores por defecto.
    pub fn load(path: Option<&Path>) -> Result<Config, Error> {
        let path = match path.map(Path::to_path_buf).or_else(Config::default_path) {
            Some(p) => p,
            None => return Ok(Config::default()),
        };
        match std::fs::read_to_string(&path) {
            Ok(text) => {
                Config::parse(&text).map_err(|e| Error::Usage(format!("{}: {e}", path.display())))
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Config::default()),
            Err(e) => Err(Error::Usage(format!("{}: {e}", path.display()))),
        }
    }

    pub fn parse(text: &str) -> Result<Config, toml::de::Error> {
        let mut cfg: Config = toml::from_str(text)?;
        cfg.mole_path = cfg.mole_path.as_deref().map(expand_tilde);
        Ok(cfg)
    }
}

/// `<datos>`: `$XDG_DATA_HOME/crewdeck` o `~/.local/share/crewdeck`, igual en macOS y Linux.
pub fn data_dir() -> Option<PathBuf> {
    match std::env::var_os("XDG_DATA_HOME").filter(|v| !v.is_empty()) {
        Some(x) => Some(PathBuf::from(x).join("crewdeck")),
        None => home().map(|h| h.join(".local/share/crewdeck")),
    }
}
