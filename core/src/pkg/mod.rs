//! `crewdeck core` (12.8): instala, actualiza, revierte y consulta el Mole de esta máquina a
//! partir de paquetes ya compilados, o (macOS, origen `github:tw93/Mole`) de la release oficial
//! de Mole con la serie de parches de Crewdeck aplicada aquí. Nada compila, nada usa sudo ni
//! `mo update`, y si algo falla antes del cambio, `current` y `previous` quedan como estaban.
//!
//! Reparto: `source` (de dónde viene), `verify` (firma y SHA256), `manifest` (12.3 y
//! compatibilidad), `upstream` y `patches` (release oficial + parches, U1), `smoke` (prueba de
//! humo), `install` (update), `rollback`, `status`.

pub mod install;
pub mod manifest;
pub mod patches;
pub mod rollback;
pub mod smoke;
pub mod source;
pub mod status;
pub mod upstream;
pub mod util;
pub mod verify;

use crate::config::{data_dir, Config};
use crate::contract::{CoreRollback, CoreStatus, CoreUpdate, Installed, Platform, Smoke};
use crate::error::{current_euid, Error};
use manifest::Manifest;
use serde::{Deserialize, Serialize};
use std::ffi::OsString;
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};

/// Lo que `crewdeck` añade a cada árbol instalado. Su existencia es también la marca de «árbol
/// gestionado por Crewdeck» que mira la guarda de `mo update` en macOS (P-18).
pub const INSTALLED_FILE: &str = ".crewdeck-manifest.json";

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CoreArgs {
    pub from: Option<String>,
    pub version: Option<String>,
    pub reinstall: bool,
    pub offline: bool,
    /// Tag de la release oficial de Mole que no está en `series.json` (no probado por Crewdeck) y
    /// que el usuario acepta instalar igualmente (`--allow-untested-tag`). Solo vale para ese tag.
    pub allow_untested_tag: Option<String>,
}

/// Todo lo que `pkg` y `doctor` leen del proceso, en un sitio y con valores explícitos para que
/// los tests no toquen el entorno global.
#[derive(Clone)]
pub struct Env {
    pub datos: PathBuf,
    pub home: Option<PathBuf>,
    pub platform: Platform,
    pub euid: u32,
    /// `CREWDECK_GITHUB_API` (solo pruebas).
    pub github_api: Option<String>,
    /// `CREWDECK_GITHUB_TOKEN`.
    pub token_env: Option<String>,
    /// `CREWDECK_MOLE`.
    pub mole_env: Option<OsString>,
    /// Clave pública minisign embebida al compilar (`CREWDECK_CORE_PUBKEY`).
    pub pubkey: Option<String>,
    /// Origen por defecto embebido al compilar (`CREWDECK_DEFAULT_SOURCE`).
    pub default_source: Option<String>,
}

impl std::fmt::Debug for Env {
    /// Igual que un `derive`, pero sin el valor del token.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Env")
            .field("datos", &self.datos)
            .field("home", &self.home)
            .field("platform", &self.platform)
            .field("euid", &self.euid)
            .field("github_api", &self.github_api)
            .field("token_env", &self.token_env.as_ref().map(|_| "<oculto>"))
            .field("mole_env", &self.mole_env)
            .field("pubkey", &self.pubkey)
            .field("default_source", &self.default_source)
            .finish()
    }
}

impl Env {
    pub fn from_process() -> Result<Env, Error> {
        let var = |k: &str| std::env::var(k).ok().filter(|v| !v.is_empty());
        Ok(Env {
            datos: data_dir().ok_or_else(|| {
                Error::Internal(
                    "no se puede ubicar `<datos>`: define HOME o XDG_DATA_HOME".to_string(),
                )
            })?,
            home: std::env::var_os("HOME")
                .filter(|h| !h.is_empty())
                .map(PathBuf::from),
            platform: Platform::current(),
            euid: current_euid(),
            github_api: var("CREWDECK_GITHUB_API"),
            token_env: var("CREWDECK_GITHUB_TOKEN"),
            mole_env: std::env::var_os(crate::backend::mole::ENV_MOLE),
            pubkey: option_env!("CREWDECK_CORE_PUBKEY")
                .filter(|k| !k.is_empty())
                .map(str::to_string),
            // macOS: la release oficial de Mole, parcheada aquí (U1). El origen compilado
            // (`CREWDECK_DEFAULT_SOURCE`, el paquete firmado propio) sigue disponible con
            // `--from` o `core_source`, y es el de los demás sistemas.
            default_source: if Platform::current().os == "macos" {
                Some(source::UPSTREAM.to_string())
            } else {
                option_env!("CREWDECK_DEFAULT_SOURCE")
                    .filter(|s| !s.is_empty())
                    .map(str::to_string)
            },
        })
    }

    pub fn link(&self, name: &str) -> PathBuf {
        self.datos.join(name)
    }

    pub fn staging(&self) -> PathBuf {
        self.datos.join(".staging")
    }

    pub fn tree(&self, version: &str) -> PathBuf {
        self.datos.join(format!("mole-{version}"))
    }

    /// Nombre del directorio al que apunta `current` o `previous` (enlace relativo), si existe
    /// y tiene la forma `mole-<ver>`.
    pub fn link_target(&self, name: &str) -> Result<Option<String>, Error> {
        match std::fs::read_link(self.link(name)) {
            Ok(t) => {
                let t = t
                    .to_str()
                    .filter(|t| t.strip_prefix("mole-").is_some_and(util::safe_name))
                    .ok_or_else(|| {
                        Error::CoreIntegrityFailed(format!(
                            "`{name}` apunta a algo que no es un árbol de Mole"
                        ))
                    })?;
                Ok(Some(t.to_string()))
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(Error::CoreIntegrityFailed(format!("`{name}`: {e}"))),
        }
    }
}

/// Bloqueo de `<datos>/.core.lock` (`flock`); lo suelta el sistema al cerrar el fichero, también
/// si el proceso muere.
pub struct Lock(#[allow(dead_code)] std::fs::File);

impl Lock {
    pub fn acquire(env: &Env) -> Result<Lock, Error> {
        std::fs::create_dir_all(&env.datos)
            .map_err(|e| Error::Internal(format!("{}: {e}", env.datos.display())))?;
        let path = env.datos.join(".core.lock");
        let f = std::fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(&path)
            .map_err(|e| Error::Internal(format!("{}: {e}", path.display())))?;
        // SAFETY: el descriptor es válido mientras `f` viva.
        if unsafe { libc::flock(f.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
            let e = std::io::Error::last_os_error();
            return Err(if e.raw_os_error() == Some(libc::EWOULDBLOCK) {
                Error::CoreBusy
            } else {
                Error::Internal(format!("{}: {e}", path.display()))
            });
        }
        Ok(Lock(f))
    }
}

/// Contenido de `.crewdeck-manifest.json`: el manifiesto del paquete y lo que pasó al instalar.
#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct InstalledMeta {
    pub installed_at: String,
    /// `verified` o `unsigned`.
    pub signature: String,
    pub smoke: Smoke,
    pub manifest: Manifest,
}

/// Un árbol desplegado (`current` o `previous`) ya leído.
pub struct Tree {
    pub dir: PathBuf,
    pub meta: InstalledMeta,
}

impl Tree {
    pub fn installed(&self) -> Installed {
        let m = &self.meta.manifest;
        Installed {
            version: m.version.clone(),
            mole_version: m.mole.version.clone(),
            mole_ref: m.mole.git_ref.clone(),
            mole_commit: m.mole.commit.clone(),
            patches: m.patches.iter().map(|p| p.name.clone()).collect(),
            path: self.dir.to_string_lossy().into_owned(),
            signature: self.meta.signature.clone(),
            installed_at: self.meta.installed_at.clone(),
            origin: m.upstream.as_ref().map(|u| u.source.clone()),
        }
    }
}

/// Lee el árbol al que apunta `current` o `previous`. `Ok(None)` si el enlace no existe.
pub fn read_tree(env: &Env, link: &str) -> Result<Option<Tree>, Error> {
    let Some(name) = env.link_target(link)? else {
        return Ok(None);
    };
    let dir = env.datos.join(name);
    let file = dir.join(INSTALLED_FILE);
    let bytes = std::fs::read(&file).map_err(|e| {
        Error::CoreIntegrityFailed(format!("`{link}` no tiene {INSTALLED_FILE} legible ({e})"))
    })?;
    let meta: InstalledMeta = serde_json::from_slice(&bytes)
        .map_err(|e| Error::CoreIntegrityFailed(format!("{} no es válido: {e}", file.display())))?;
    Ok(Some(Tree { dir, meta }))
}

pub fn write_meta(dir: &Path, meta: &InstalledMeta) -> Result<(), Error> {
    let tmp = dir.join(format!(".crewdeck-manifest.{}.tmp", std::process::id()));
    let text = serde_json::to_vec_pretty(meta).map_err(|e| Error::Internal(e.to_string()))?;
    std::fs::write(&tmp, text)
        .and_then(|()| std::fs::rename(&tmp, dir.join(INSTALLED_FILE)))
        .map_err(|e| {
            let _ = std::fs::remove_file(&tmp);
            Error::Internal(format!("{}: {e}", dir.display()))
        })
}

pub fn installed_in(env: &Env) -> Result<Option<Installed>, Error> {
    Ok(read_tree(env, "current")?.map(|t| t.installed()))
}

/// Lee `current`; lo usa `--version` (C-19). Sin paquetes, `Ok(None)`.
pub fn installed(_cfg: &Config) -> Result<Option<Installed>, Error> {
    match Env::from_process() {
        Ok(env) => installed_in(&env),
        Err(_) => Ok(None),
    }
}

pub fn status(cfg: &Config, args: &CoreArgs) -> Result<CoreStatus, Error> {
    status::status(&Env::from_process()?, cfg, args)
}

pub fn update(cfg: &Config, args: &CoreArgs) -> Result<CoreUpdate, Error> {
    install::update(&Env::from_process()?, cfg, args)
}

pub fn rollback(_cfg: &Config) -> Result<CoreRollback, Error> {
    rollback::rollback(&Env::from_process()?)
}
