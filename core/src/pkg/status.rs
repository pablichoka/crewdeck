//! `crewdeck core status` (12.8) y la consulta de «hay una versión más nueva», que también usa
//! `doctor --online`. Aquí no se instala nada: lo que se lee del origen es solo informativo y
//! `core update` lo vuelve a verificar entero.

use super::install::CREWDECK_VERSION;
use super::manifest::{Index, Manifest};
use super::source::{self, Origin, SMALL_LIMIT};
use super::{read_tree, CoreArgs, Env};
use crate::config::Config;
use crate::contract::{Available, CoreStatus, SCHEMA_VERSION};
use crate::error::Error;

/// Máximo dos peticiones: la lista de releases (o `index.json`) y el manifiesto.
pub fn try_available(
    env: &Env,
    src: &source::Source,
    installed: Option<&Manifest>,
) -> Result<Available, Error> {
    if src.is_upstream() {
        return super::upstream::available(
            env,
            src,
            installed,
            &super::patches::Series::embedded(),
        );
    }
    let origin = Origin::open(env, src, None)?;
    let name = match origin.version_hint() {
        Some(_) => origin
            .asset_ending(&format!(
                "-{}-{}.manifest.json",
                env.platform.os, env.platform.arch
            ))
            .ok_or_else(|| {
                Error::CorePackageNotFound(format!(
                    "la release no tiene paquete para {}-{}",
                    env.platform.os, env.platform.arch
                ))
            })?,
        None => {
            let index = Index::parse(&origin.get("index.json", SMALL_LIMIT)?)?;
            index.manifest_for(&env.platform)?.to_string()
        }
    };
    let latest = Manifest::parse(&origin.get(&name, SMALL_LIMIT)?)?;
    let compatible = latest
        .check_compat(&env.platform, SCHEMA_VERSION, CREWDECK_VERSION)
        .and_then(|()| latest.check_patches())
        .is_ok();
    Ok(Available {
        checked: true,
        newer: Some(installed.is_none_or(|i| latest.key() > i.key())),
        version: Some(latest.version),
        compatible: Some(compatible),
        error: None,
    })
}

fn failed(e: &Error) -> Available {
    Available {
        checked: true,
        version: None,
        newer: None,
        compatible: None,
        error: Some(e.kind().to_string()),
    }
}

pub fn status(env: &Env, cfg: &Config, args: &CoreArgs) -> Result<CoreStatus, Error> {
    let current = read_tree(env, "current")?;
    let previous = read_tree(env, "previous")?;
    let (source, available) = match source::resolve(env, cfg, args.from.as_deref()) {
        Ok(Some(src)) => {
            let available = if args.offline {
                unchecked()
            } else {
                let have = current.as_ref().map(|c| &c.meta.manifest);
                try_available(env, &src, have).unwrap_or_else(|e| failed(&e))
            };
            (Some(src.contract()), available)
        }
        Ok(None) => (None, unchecked()),
        // Un origen mal escrito se informa, no tumba `status` (sale con 0 si puede leer lo local).
        Err(e) => (None, failed(&e)),
    };
    Ok(CoreStatus {
        platform: env.platform.clone(),
        installed: current.map(|t| t.installed()),
        previous: previous.map(|t| t.installed()),
        source,
        available,
    })
}

fn unchecked() -> Available {
    Available {
        checked: false,
        version: None,
        newer: None,
        compatible: None,
        error: None,
    }
}
