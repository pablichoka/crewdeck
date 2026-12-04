//! `crewdeck core rollback` (12.8): vuelve a `previous` solo si pasa lo mismo que una
//! actualización (compatibilidad, SHA256 de cada fichero y prueba de humo); un segundo
//! `rollback` deshace el primero.

use super::install::CREWDECK_VERSION;
use super::util::set_symlink;
use super::{read_tree, smoke, verify, Env, Lock};
use crate::contract::{CoreRollback, SCHEMA_VERSION};
use crate::error::Error;

pub fn rollback(env: &Env) -> Result<CoreRollback, Error> {
    // Sin <datos> no hay nada que revertir ni motivo para crearlo.
    if !env.datos.is_dir() {
        return Err(Error::CoreNoPrevious);
    }
    let _lock = Lock::acquire(env)?;
    let prev_name = env.link_target("previous")?.ok_or(Error::CoreNoPrevious)?;
    let prev = read_tree(env, "previous")?.ok_or(Error::CoreNoPrevious)?;
    let cur_name = env
        .link_target("current")?
        .ok_or_else(|| Error::Internal("hay `previous` pero no `current`".to_string()))?;
    let cur = read_tree(env, "current")?
        .ok_or_else(|| Error::Internal("hay `previous` pero no `current`".to_string()))?;

    let m = &prev.meta.manifest;
    m.check_compat(&env.platform, SCHEMA_VERSION, CREWDECK_VERSION)?;
    m.check_patches()?;
    verify::verify_tree(&prev.dir, m)?;
    smoke::run(&prev.dir, m, false)?;

    set_symlink(&env.link("previous"), &cur_name)
        .map_err(|e| Error::Internal(format!("previous: {e}")))?;
    set_symlink(&env.link("current"), &prev_name)
        .map_err(|e| Error::Internal(format!("current: {e}")))?;
    Ok(CoreRollback {
        from: cur.installed(),
        to: prev.installed(),
    })
}
