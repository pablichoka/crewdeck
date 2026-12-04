//! `crewdeck core update` (12.8, P-14): verificar, desempaquetar aparte, probar y solo entonces
//! cambiar `current`. `previous` guarda siempre lo que había.

use super::manifest::{Index, Manifest};
use super::smoke;
use super::source::{self, Origin, ARCHIVE_LIMIT, SMALL_LIMIT};
use super::util::{now_iso, set_symlink, TempDir};
use super::verify::{self, Signature, Sums};
use super::{read_tree, write_meta, CoreArgs, Env, InstalledMeta, Lock};
use crate::backend::nosudo;
use crate::config::Config;
use crate::contract::{CoreUpdate, Smoke, UpdateResult, SCHEMA_VERSION};
use crate::error::Error;
use flate2::read::GzDecoder;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Component, Path, PathBuf};

pub const CREWDECK_VERSION: &str = env!("CARGO_PKG_VERSION");

/// Techos del desempaquetado: un archivo con más no es un paquete de Mole.
const MAX_UNPACKED: u64 = 1024 * 1024 * 1024;
const MAX_ENTRIES: usize = 100_000;

/// Un paquete del origen ya verificado (firma y SHA256 de cada pieza que se interpretó).
pub struct Verified {
    pub manifest: Manifest,
    pub signature: Signature,
    pub sums: Sums,
}

/// Pasos 1 y 2 de 12.8 hasta el manifiesto: `SHA256SUMS` (y firma), `index.json` y el manifiesto
/// del paquete de esta máquina, cada uno comprobado contra `SHA256SUMS` antes de parsearlo.
pub fn fetch_verified(env: &Env, origin: &Origin) -> Result<Verified, Error> {
    let sums_bytes = origin.get("SHA256SUMS", SMALL_LIMIT)?;
    let sig = origin.get_optional("SHA256SUMS.minisig", SMALL_LIMIT)?;
    let signature = verify::verify_signature(&sums_bytes, sig.as_deref(), env.pubkey.as_deref())?;
    let sums = Sums::parse(&sums_bytes)?;
    let index_bytes = origin.get("index.json", SMALL_LIMIT)?;
    sums.check_bytes("index.json", &index_bytes)?;
    let index = Index::parse(&index_bytes)?;
    let name = index.manifest_for(&env.platform)?;
    let manifest_bytes = origin.get(name, SMALL_LIMIT)?;
    sums.check_bytes(name, &manifest_bytes)?;
    let manifest = Manifest::parse(&manifest_bytes)?;
    if manifest.version != index.version {
        return Err(Error::CoreIntegrityFailed(format!(
            "index.json dice {} y el manifiesto {}",
            index.version, manifest.version
        )));
    }
    Ok(Verified {
        manifest,
        signature,
        sums,
    })
}

fn unsafe_archive(why: impl std::fmt::Display) -> Error {
    Error::CoreIntegrityFailed(format!("archivo inseguro o ilegible: {why}"))
}

/// Ruta de una entrada del tar: solo componentes normales y bajo `root`.
fn entry_path(raw: &Path, root: &str) -> Result<PathBuf, Error> {
    let mut parts = Vec::new();
    for c in raw.components() {
        match c {
            Component::Normal(p) => parts.push(p),
            _ => {
                return Err(unsafe_archive(format!(
                    "ruta no permitida: {}",
                    raw.display()
                )));
            }
        }
    }
    if parts.first().is_none_or(|p| *p != root) {
        return Err(unsafe_archive(format!(
            "{} está fuera de {root}/",
            raw.display()
        )));
    }
    Ok(parts.into_iter().collect())
}

/// Desempaqueta `archive` en `out` (que debe estar vacío) con las reglas de 12.2: solo ficheros
/// y directorios, rutas bajo la raíz sin `..` ni absolutas, permisos 644 o 755. No sigue ni
/// crea enlaces, así que nada puede salir de `out`.
fn extract(archive: &Path, out: &Path, root: &str) -> Result<(), Error> {
    let file = std::fs::File::open(archive).map_err(unsafe_archive)?;
    let mut tar = tar::Archive::new(GzDecoder::new(file));
    let (mut total, mut count) = (0u64, 0usize);
    for entry in tar.entries().map_err(unsafe_archive)? {
        let mut entry = entry.map_err(unsafe_archive)?;
        count += 1;
        total += entry.size();
        if count > MAX_ENTRIES || total > MAX_UNPACKED {
            return Err(unsafe_archive("demasiadas entradas o demasiado grande"));
        }
        let raw = entry.path().map_err(unsafe_archive)?.into_owned();
        let dest = out.join(entry_path(&raw, root)?);
        let ty = entry.header().entry_type();
        let mut dirs = std::fs::DirBuilder::new();
        dirs.recursive(true).mode(0o755);
        if ty.is_dir() {
            dirs.create(&dest).map_err(unsafe_archive)?;
            continue;
        }
        if !ty.is_file() {
            return Err(unsafe_archive(format!(
                "{}: solo se admiten ficheros y directorios",
                raw.display()
            )));
        }
        let mode = entry.header().mode().map_err(unsafe_archive)? & 0o7777;
        if mode != 0o644 && mode != 0o755 {
            return Err(unsafe_archive(format!(
                "{}: permisos {mode:o} (solo 644 o 755)",
                raw.display()
            )));
        }
        if let Some(parent) = dest.parent() {
            dirs.create(parent).map_err(unsafe_archive)?;
        }
        let mut f = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(mode)
            .open(&dest)
            .map_err(|e| unsafe_archive(format!("{}: {e}", raw.display())))?;
        std::io::copy(&mut entry, &mut f).map_err(unsafe_archive)?;
        std::fs::set_permissions(&dest, std::fs::Permissions::from_mode(mode))
            .map_err(unsafe_archive)?;
    }
    if !out.join(root).is_dir() {
        return Err(unsafe_archive(format!("no contiene la carpeta {root}/")));
    }
    Ok(())
}

/// Paso 8: borra los `mole-*` a los que no apuntan ni `current` ni `previous`.
fn cleanup(env: &Env) {
    let keep: Vec<String> = ["current", "previous"]
        .iter()
        .filter_map(|l| env.link_target(l).ok().flatten())
        .collect();
    let Ok(rd) = std::fs::read_dir(&env.datos) else {
        return;
    };
    for e in rd.flatten() {
        let name = e.file_name().to_string_lossy().into_owned();
        let is_tree = name.starts_with("mole-") && e.file_type().is_ok_and(|t| t.is_dir());
        if is_tree && !keep.contains(&name) {
            let _ = std::fs::remove_dir_all(e.path());
        }
    }
}

pub fn update(env: &Env, cfg: &Config, args: &CoreArgs) -> Result<CoreUpdate, Error> {
    let _lock = Lock::acquire(env)?;
    let _ = std::fs::remove_dir_all(env.staging());

    let src = source::require(source::resolve(env, cfg, args.from.as_deref())?)?;
    if src.is_upstream() {
        return super::upstream::update(env, &src, args, &super::patches::Series::embedded());
    }
    let origin = Origin::open(env, &src, args.version.as_deref())?;
    let Verified {
        manifest,
        signature,
        sums,
    } = fetch_verified(env, &origin)?;
    if args
        .version
        .as_ref()
        .is_some_and(|v| *v != manifest.version)
    {
        return Err(Error::CorePackageNotFound(format!(
            "el origen tiene {} y no la versión pedida",
            manifest.version
        )));
    }
    manifest.check_compat(&env.platform, SCHEMA_VERSION, CREWDECK_VERSION)?;
    manifest.check_patches()?;

    // `current` ilegible no impide actualizar: es justo lo que `--reinstall` arregla.
    let current = read_tree(env, "current").ok().flatten();
    if let Some(c) = &current {
        let have = &c.meta.manifest;
        if have.version == manifest.version && !args.reinstall {
            return Ok(CoreUpdate {
                result: UpdateResult::AlreadyCurrent,
                from: Some(c.installed()),
                to: c.installed(),
                signature: c.meta.signature.clone(),
                smoke: c.meta.smoke.clone(),
            });
        }
        if args.version.is_none() && manifest.key() < have.key() {
            return Err(Error::CorePackageNotFound(format!(
                "el origen tiene {}, más antigua que la instalada ({}): usa --version {} para forzarla o `core rollback`",
                manifest.version, have.version, manifest.version
            )));
        }
    }

    // Paso 4: todo en `.staging/`; al soltar `stg` se borra, salga bien o mal.
    std::fs::create_dir_all(env.staging())
        .map_err(|e| Error::Internal(format!("{}: {e}", env.staging().display())))?;
    let stg = TempDir::new_in(&env.staging(), &format!("{}-", manifest.version))?;
    let archive = stg.path().join("archive.tar.gz");
    let (sha, size) = origin.download(
        &manifest.archive.name,
        &archive,
        manifest.archive.size.min(ARCHIVE_LIMIT),
    )?;
    sums.check(&manifest.archive.name, &sha)?;
    if sha != manifest.archive.sha256 || size != manifest.archive.size {
        return Err(Error::CoreIntegrityFailed(format!(
            "{} no coincide con su manifiesto (SHA256 o tamaño)",
            manifest.archive.name
        )));
    }
    let out = stg.path().join("out");
    std::fs::create_dir(&out).map_err(|e| Error::Internal(format!("{}: {e}", out.display())))?;
    extract(&archive, &out, &manifest.root)?;
    let staged = out.join(&manifest.root);
    verify::verify_tree(&staged, &manifest)?;
    let meta = InstalledMeta {
        installed_at: now_iso(),
        signature: signature.as_str().to_string(),
        smoke: Smoke {
            version: false,
            status_json: false,
            analyze_json: false,
            sudo_blocked: false,
            update_guard: false,
            clean_json: None,
        },
        manifest,
    };
    write_meta(&staged, &meta)?;
    finish(
        env,
        args.reinstall,
        &stg,
        &staged,
        meta,
        current,
        SmokeMode {
            deep: false,
            isolate: false,
        },
    )
}

/// Cómo se prueba el árbol en staging: `deep` añade `clean --dry-run --json`; `isolate` corre la
/// prueba con `HOME` de scratch y sin red (tag que Crewdeck no ha probado).
#[derive(Clone, Copy)]
pub(super) struct SmokeMode {
    pub deep: bool,
    pub isolate: bool,
}

/// Pasos 5 a 8 de 12.8, comunes a los dos orígenes: decidir qué hacer con un árbol del mismo
/// nombre, prueba de humo en staging (con `deep`, también `clean --dry-run --json`), colocar el
/// árbol, mover `previous` y `current` y limpiar. Hasta el `rename` final no se toca nada vivo.
/// Con `isolate` la prueba de humo corre aislada (ver `smoke::Recorder::isolate`).
pub(super) fn finish(
    env: &Env,
    reinstall: bool,
    stg: &TempDir,
    staged: &std::path::Path,
    mut meta: InstalledMeta,
    current: Option<super::Tree>,
    mode: SmokeMode,
) -> Result<CoreUpdate, Error> {
    let name = format!("mole-{}", meta.manifest.version);
    let fin = env.datos.join(&name);
    let io = |e: std::io::Error| Error::Internal(format!("{}: {e}", fin.display()));
    // Qué hacer con el árbol de ese nombre, decidido antes de probar nada.
    enum Place {
        New,
        Keep,
        Replace,
    }
    let place = if fin.symlink_metadata().is_err() {
        Place::New
    } else {
        match verify::verify_tree(&fin, &meta.manifest) {
            Ok(_) => Place::Keep,
            Err(_) if reinstall => Place::Replace,
            Err(e) => return Err(e),
        }
    };

    // La prueba de humo corre en staging: si falla, el árbol vivo no se ha tocado.
    nosudo::ensure(&env.datos)?;
    meta.smoke = smoke::run_opts(staged, &meta.manifest, mode.deep, mode.isolate)?;
    write_meta(staged, &meta)?;
    match place {
        Place::Keep => write_meta(&fin, &meta)?,
        Place::New => std::fs::rename(staged, &fin).map_err(io)?,
        Place::Replace => {
            // Se aparta el dañado (se borra con `stg`) y se pone el probado; si falla, se devuelve.
            let old = stg.path().join("old");
            std::fs::rename(&fin, &old).map_err(io)?;
            if let Err(e) = std::fs::rename(staged, &fin) {
                let _ = std::fs::rename(&old, &fin);
                return Err(io(e));
            }
        }
    }

    // Paso 7: `previous` ← lo que apuntaba `current`; luego `current` ← el nuevo.
    let from = current.as_ref().map(|c| c.installed());
    let was = env.link_target("current").ok().flatten();
    if was.as_deref() != Some(name.as_str()) {
        if let Some(t) = &was {
            set_symlink(&env.link("previous"), t)
                .map_err(|e| Error::Internal(format!("previous: {e}")))?;
        }
        set_symlink(&env.link("current"), &name)
            .map_err(|e| Error::Internal(format!("current: {e}")))?;
    }
    cleanup(env);

    let to = super::Tree {
        dir: fin,
        meta: meta.clone(),
    }
    .installed();
    let same = from.as_ref().is_some_and(|f| f.version == to.version);
    Ok(CoreUpdate {
        result: if same {
            UpdateResult::Reinstalled
        } else {
            UpdateResult::Updated
        },
        from,
        to,
        signature: meta.signature,
        smoke: meta.smoke,
    })
}
