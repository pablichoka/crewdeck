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

/// `[mcp]` de `config.toml`: ajustes de `crewdeck mcp` (docs/mcp.md).
#[derive(Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(default, deny_unknown_fields)]
pub struct McpConfig {
    /// Publica `crewdeck_clean_apply` y `crewdeck_optimize_apply`. Por defecto no.
    pub allow_apply: bool,
    /// Máximo de elementos por lista en una respuesta; el resto se trunca con indicador.
    pub max_items: usize,
    /// Tope en bytes del JSON estructurado de una respuesta.
    pub max_bytes: usize,
}

impl Default for McpConfig {
    fn default() -> Self {
        McpConfig {
            allow_apply: false,
            max_items: 200,
            max_bytes: 256 * 1024,
        }
    }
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
    #[serde(default)]
    pub mcp: McpConfig,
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mcp_defaults_are_read_only() {
        let c = Config::parse("").unwrap();
        assert_eq!(c.mcp, McpConfig::default());
        assert!(!c.mcp.allow_apply);
    }

    #[test]
    fn mcp_section_is_parsed_and_strict() {
        let c = Config::parse("[mcp]\nallow_apply = true\nmax_items = 5\n").unwrap();
        assert!(c.mcp.allow_apply);
        assert_eq!((c.mcp.max_items, c.mcp.max_bytes), (5, 256 * 1024));
        assert!(Config::parse("[mcp]\nallow_aply = true\n").is_err());
        assert!(Config::parse("[mcp]\nallow_apply = \"si\"\n").is_err());
    }
}
