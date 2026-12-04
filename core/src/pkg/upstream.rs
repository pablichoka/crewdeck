//! `crewdeck core update` desde la release oficial de Mole (`github:tw93/Mole`, U1).
//!
//! Baja de la release más reciente el zip del código (`zipball`), `binaries-darwin-<arch>.tar.gz`
//! y `SHA256SUMS`; comprueba el SHA256 de cada pieza que figura en esa lista; **aplica en esta
//! máquina la serie de parches de Crewdeck** (`patches`); arma el árbol (`mole`, `mo`, `bin/`,
//! `lib/`, `LICENSE` más los dos binarios Go oficiales); lo prueba con la prueba de humo (más
//! `clean --dry-run --json`) y solo entonces lo coloca igual que el otro origen (`install::finish`).
//! Si un parche no aplica o la prueba falla, la instalación vigente no se toca y nunca se ejecuta
//! un Mole sin parchear.
//!
//! La release oficial no tiene firma minisign: la integridad es TLS más el `SHA256SUMS` de la
//! propia release, y el zip del código (que no figura en esa lista) se ancla al commit con el que
//! se probó cada tag (`series.json`, campo `tested`) y se registra su SHA256 en el manifiesto.

use super::install::{finish, SmokeMode, CREWDECK_VERSION};
use super::manifest::{
    Archive, FileEntry, Manifest, MoleInfo, Patch, SchemaCompat, UpstreamAsset, UpstreamInfo,
    VersionKey, FORMAT,
};
use super::patches::{self, Series};
use super::source::{self, upstream_version, Origin, Source, SMALL_LIMIT, ZIPBALL};
use super::util::{is_sha256, now_iso, safe_name, sha256_file, TempDir};
use super::verify::Sums;
use super::{read_tree, write_meta, CoreArgs, Env, InstalledMeta, Lock};
use crate::contract::{Available, CoreUpdate, Platform, Smoke, UpdateResult, SCHEMA_VERSION};
use crate::error::Error;
use flate2::read::GzDecoder;
use std::io::Read;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

/// Techos: un archivo con más no es lo que dice ser.
const ZIP_LIMIT: u64 = 64 * 1024 * 1024;
const ZIP_UNPACKED_LIMIT: u64 = 256 * 1024 * 1024;
const ZIP_MAX_ENTRIES: usize = 20_000;
const BINARIES_LIMIT: u64 = 64 * 1024 * 1024;
const BINARY_LIMIT: u64 = 64 * 1024 * 1024;
const BINARIES_MAX_ENTRIES: usize = 16;

/// Lo que se extrae del zip del código: lo que acaba en el árbol más `tests/`, que algunos
/// parches tocan.
const WANTED: [&str; 6] = ["mole", "mo", "LICENSE", "bin", "lib", "tests"];
/// Lo que forma el árbol instalado (igual que el paquete propio de macOS).
const KEPT: [&str; 5] = ["mole", "mo", "LICENSE", "bin", "lib"];

fn integrity(msg: impl std::fmt::Display) -> Error {
    Error::CoreIntegrityFailed(msg.to_string())
}

fn io_err(p: &Path, e: std::io::Error) -> Error {
    Error::Internal(format!("{}: {e}", p.display()))
}

/// Nombre del sufijo de plataforma de la release (`arm64`, `amd64`).
fn asset_arch(platform: &Platform) -> Result<&'static str, Error> {
    if platform.os != "macos" {
        return Err(Error::CorePackageNotFound(format!(
            "la release oficial de tw93/Mole solo trae binarios para macOS y esta máquina es {}: en {} usa el paquete propio de Crewdeck (--from <carpeta|URL> o `core_source` en config.toml, ver docs/update-mole.md)",
            platform.os, platform.os
        )));
    }
    match platform.arch.as_str() {
        "aarch64" => Ok("arm64"),
        "x86_64" => Ok("amd64"),
        other => Err(Error::CorePackageNotFound(format!(
            "la release oficial de tw93/Mole no trae binarios para la arquitectura {other}"
        ))),
    }
}

fn binaries_name(sfx: &str) -> String {
    format!("binaries-darwin-{sfx}.tar.gz")
}

/// `1.75.0` o `V1.75.0` → el tag `V1.75.0`.
fn tag_from_arg(v: &str) -> String {
    if v.starts_with('V') {
        v.to_string()
    } else {
        format!("V{v}")
    }
}

/// Versión de paquete de un árbol parcheado: `1.75.0-cd1` (en pantalla, `1.75.0+cd1`).
pub fn package_version(upstream: &str, level: u64) -> String {
    format!("{upstream}-cd{level}")
}

/// `1.75.0-cd1` → `1.75.0+cd1`, la forma que se enseña (`+` no cabe en un nombre de directorio).
pub fn display_version(version: &str) -> String {
    match version.rsplit_once("-cd") {
        Some((v, n)) if n.bytes().all(|b| b.is_ascii_digit()) && !n.is_empty() => {
            format!("{v}+cd{n}")
        }
        _ => version.to_string(),
    }
}

// ---------------------------------------------------------------------------------------------
// Consulta (core status y `core update --check`): una sola petición a la API

pub fn available(
    env: &Env,
    src: &Source,
    installed: Option<&Manifest>,
    series: &Series,
) -> Result<Available, Error> {
    let sfx = asset_arch(&env.platform)?;
    let origin = Origin::open_upstream(env, src, None)?;
    let tag = origin.release_tag().unwrap_or_default().to_string();
    let v = upstream_version(&tag)
        .ok_or_else(|| integrity(format!("tag de release no esperado: {tag}")))?;
    let version = package_version(&v, series.level);
    let has_assets = origin.has_asset(&binaries_name(sfx)) && origin.has_asset("SHA256SUMS");
    let crewdeck_ok = super::manifest::semver_ge(CREWDECK_VERSION, &series.min_crewdeck);
    Ok(Available {
        checked: true,
        newer: Some(installed.is_none_or(|i| {
            VersionKey::from_version(&version) > VersionKey::from_version(&i.version)
        })),
        version: Some(version),
        compatible: Some(has_assets && crewdeck_ok),
        error: None,
    })
}

// ---------------------------------------------------------------------------------------------
// Extracción protegida

/// Extrae del zip del código lo que va en `WANTED` a `out` (que debe estar vacío) y devuelve el
/// commit que GitHub deja en el comentario del zip. Sin rutas absolutas ni `..` (`enclosed_name`),
/// sin crear enlaces (los que están fuera de lo que se instala se ignoran; dentro, es un error),
/// con tope de entradas y de bytes descomprimidos.
fn extract_zip(zip_path: &Path, out: &Path) -> Result<String, Error> {
    let bad = |why: String| integrity(format!("zip del código inseguro o ilegible: {why}"));
    let file = std::fs::File::open(zip_path).map_err(|e| bad(e.to_string()))?;
    let mut zip = zip::ZipArchive::new(file).map_err(|e| bad(e.to_string()))?;
    if zip.len() > ZIP_MAX_ENTRIES {
        return Err(bad(format!("{} entradas", zip.len())));
    }
    let comment = String::from_utf8_lossy(zip.comment()).trim().to_string();
    if comment.len() != 40 || !comment.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(bad(
            "no trae el commit en el comentario (¿no es un zipball de GitHub?)".to_string(),
        ));
    }
    let mut budget = ZIP_UNPACKED_LIMIT;
    let mut top: Option<String> = None;
    let mut dirs = std::fs::DirBuilder::new();
    dirs.recursive(true).mode(0o755);
    for i in 0..zip.len() {
        let mut entry = zip.by_index(i).map_err(|e| bad(e.to_string()))?;
        let name = entry.name().to_string();
        let rel = entry
            .enclosed_name()
            .ok_or_else(|| bad(format!("ruta no permitida: {name}")))?;
        let mut comps = rel.components();
        let first = comps
            .next()
            .and_then(|c| c.as_os_str().to_str().map(str::to_string))
            .ok_or_else(|| bad(format!("ruta vacía: {name}")))?;
        match &top {
            None => {
                if !safe_name(&first) {
                    return Err(bad(format!("carpeta raíz no válida: {first}")));
                }
                top = Some(first);
            }
            Some(t) if *t == first => {}
            Some(_) => return Err(bad(format!("{name} está fuera de la carpeta raíz"))),
        }
        let inner: PathBuf = comps.collect();
        let Some(head) = inner
            .components()
            .next()
            .and_then(|c| c.as_os_str().to_str())
        else {
            continue; // la propia carpeta raíz
        };
        let is_symlink = entry
            .unix_mode()
            .is_some_and(|m| m & 0o170_000 == 0o120_000);
        if !WANTED.contains(&head) {
            continue; // fuera de lo que usamos (ni se mira)
        }
        if is_symlink {
            return Err(bad(format!("{name} es un enlace simbólico")));
        }
        let dest = out.join(&inner);
        if entry.is_dir() {
            dirs.create(&dest)
                .map_err(|e| bad(format!("{name}: {e}")))?;
            continue;
        }
        if !entry.is_file() {
            return Err(bad(format!("{name}: solo se admiten ficheros y carpetas")));
        }
        if entry.size() > budget {
            return Err(bad("demasiado grande una vez descomprimido".to_string()));
        }
        if let Some(parent) = dest.parent() {
            dirs.create(parent)
                .map_err(|e| bad(format!("{name}: {e}")))?;
        }
        let exec = entry.unix_mode().is_some_and(|m| m & 0o111 != 0);
        let mut f = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(if exec { 0o755 } else { 0o644 })
            .open(&dest)
            .map_err(|e| bad(format!("{name}: {e}")))?;
        let n = std::io::copy(&mut (&mut entry).take(budget + 1), &mut f)
            .map_err(|e| bad(format!("{name}: {e}")))?;
        if n > budget {
            return Err(bad("demasiado grande una vez descomprimido".to_string()));
        }
        budget -= n;
        std::fs::set_permissions(
            &dest,
            std::fs::Permissions::from_mode(if exec { 0o755 } else { 0o644 }),
        )
        .map_err(|e| bad(format!("{name}: {e}")))?;
    }
    top.ok_or_else(|| bad("vacío".to_string()))?;
    Ok(comment)
}

/// Extrae `analyze-darwin-<sfx>` y `status-darwin-<sfx>` (y nada más) del tar de binarios.
/// Devuelve las rutas de los dos ficheros en `out`.
fn extract_binaries(archive: &Path, out: &Path, sfx: &str) -> Result<(PathBuf, PathBuf), Error> {
    let bad = |why: String| {
        integrity(format!(
            "binaries-darwin-{sfx}.tar.gz inseguro o ilegible: {why}"
        ))
    };
    let file = std::fs::File::open(archive).map_err(|e| bad(e.to_string()))?;
    let mut tar = tar::Archive::new(GzDecoder::new(file));
    let want = [
        format!("analyze-darwin-{sfx}"),
        format!("status-darwin-{sfx}"),
    ];
    let mut got: Vec<PathBuf> = Vec::new();
    let mut count = 0usize;
    for entry in tar.entries().map_err(|e| bad(e.to_string()))? {
        let mut entry = entry.map_err(|e| bad(e.to_string()))?;
        count += 1;
        if count > BINARIES_MAX_ENTRIES {
            return Err(bad("demasiadas entradas".to_string()));
        }
        let raw = entry.path().map_err(|e| bad(e.to_string()))?.into_owned();
        let name = raw
            .to_str()
            .map(|s| s.strip_prefix("./").unwrap_or(s).to_string())
            .unwrap_or_default();
        if !entry.header().entry_type().is_file() || !want.contains(&name) {
            return Err(bad(format!(
                "entrada inesperada `{}` (solo se admiten {} y {})",
                raw.display(),
                want[0],
                want[1]
            )));
        }
        if got
            .iter()
            .any(|g| g.file_name().and_then(|f| f.to_str()) == Some(name.as_str()))
        {
            return Err(bad(format!("{name} repetido")));
        }
        if entry.size() > BINARY_LIMIT {
            return Err(bad(format!("{name} demasiado grande")));
        }
        let dest = out.join(&name);
        let mut f = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o755)
            .open(&dest)
            .map_err(|e| bad(format!("{name}: {e}")))?;
        let n = std::io::copy(&mut (&mut entry).take(BINARY_LIMIT + 1), &mut f)
            .map_err(|e| bad(format!("{name}: {e}")))?;
        if n > BINARY_LIMIT {
            return Err(bad(format!("{name} demasiado grande")));
        }
        got.push(dest);
    }
    if got.len() != 2 {
        return Err(bad("faltan binarios".to_string()));
    }
    let find = |n: &str| -> PathBuf { out.join(n) };
    Ok((find(&want[0]), find(&want[1])))
}

// ---------------------------------------------------------------------------------------------
// Armar el árbol

fn copy_tree(from: &Path, to: &Path) -> Result<(), Error> {
    let mut dirs = std::fs::DirBuilder::new();
    dirs.recursive(true).mode(0o755);
    dirs.create(to).map_err(|e| io_err(to, e))?;
    for e in std::fs::read_dir(from).map_err(|e| io_err(from, e))? {
        let e = e.map_err(|e| io_err(from, e))?;
        let ty = e.file_type().map_err(|e| io_err(from, e))?;
        let dest = to.join(e.file_name());
        if ty.is_dir() {
            copy_tree(&e.path(), &dest)?;
        } else if ty.is_file() {
            let exec = e
                .metadata()
                .map_err(|e| io_err(from, e))?
                .permissions()
                .mode()
                & 0o111
                != 0;
            std::fs::copy(e.path(), &dest).map_err(|e| io_err(&dest, e))?;
            std::fs::set_permissions(
                &dest,
                std::fs::Permissions::from_mode(if exec { 0o755 } else { 0o644 }),
            )
            .map_err(|e| io_err(&dest, e))?;
        } else {
            return Err(integrity(format!(
                "{}: no es un fichero ni una carpeta",
                e.path().display()
            )));
        }
    }
    Ok(())
}

fn list_files(root: &Path, rel: &str, out: &mut Vec<FileEntry>) -> Result<(), Error> {
    let mut names: Vec<_> = std::fs::read_dir(root.join(rel))
        .map_err(|e| io_err(root, e))?
        .collect::<Result<_, _>>()
        .map_err(|e| io_err(root, e))?;
    names.sort_by_key(|e| e.file_name());
    for e in names {
        let name = e
            .file_name()
            .into_string()
            .map_err(|_| integrity("nombre no UTF-8 en el árbol"))?;
        let path = if rel.is_empty() {
            name
        } else {
            format!("{rel}/{name}")
        };
        let ty = e.file_type().map_err(|e| io_err(root, e))?;
        if ty.is_dir() {
            list_files(root, &path, out)?;
        } else if ty.is_file() {
            let (sha, _) = sha256_file(&e.path()).map_err(|e| io_err(root, e))?;
            let mode = e
                .metadata()
                .map_err(|e| io_err(root, e))?
                .permissions()
                .mode()
                & 0o7777;
            out.push(FileEntry {
                path,
                sha256: sha,
                mode: format!("{mode:o}"),
            });
        } else {
            return Err(integrity(format!(
                "{path}: no es un fichero ni una carpeta"
            )));
        }
    }
    Ok(())
}

/// `VERSION="x.y.z"` del script `mole`: la versión que dice el propio código.
fn declared_version(mole: &Path) -> Option<String> {
    let text = std::fs::read_to_string(mole).ok()?;
    text.lines()
        .find_map(|l| l.strip_prefix("VERSION=\""))
        .and_then(|r| r.split('"').next())
        .map(str::to_string)
}

fn notice(tag: &str, commit: &str, series: &Series) -> String {
    let patches: Vec<&str> = series.patches.iter().map(|p| p.name.as_str()).collect();
    format!(
        "# Crewdeck: aviso sobre este árbol\n\nEste árbol contiene Mole (https://github.com/tw93/Mole, GPL-3.0), release `{tag}`, commit `{commit}`, descargado de la release oficial y modificado en esta máquina por Crewdeck {CREWDECK_VERSION} con los parches `{}`. Los binarios `bin/analyze-go` y `bin/status-go` son los de la release oficial, sin modificar. Fuente correspondiente: el zip del código de esa release más los parches de `patches/macos/` del repo de Crewdeck. Crewdeck no es un producto del proyecto Mole ni está respaldado por él.\n",
        patches.join(", ")
    )
}

// ---------------------------------------------------------------------------------------------
// update

pub fn update(
    env: &Env,
    src: &Source,
    args: &CoreArgs,
    series: &Series,
) -> Result<CoreUpdate, Error> {
    // El llamador (`install::update`) ya tiene el bloqueo y la carpeta de staging limpia.
    let sfx = asset_arch(&env.platform)?;
    let want_tag = args.version.as_deref().map(tag_from_arg);
    let origin = Origin::open_upstream(env, src, want_tag.as_deref())?;
    let tag = origin.release_tag().unwrap_or_default().to_string();
    let upstream_ver = upstream_version(&tag)
        .ok_or_else(|| integrity(format!("tag de release no esperado: {tag}")))?;
    let version = package_version(&upstream_ver, series.level);

    let current = read_tree(env, "current").ok().flatten();
    if let Some(c) = &current {
        let have = &c.meta.manifest;
        if have.version == version && !args.reinstall {
            return Ok(CoreUpdate {
                result: UpdateResult::AlreadyCurrent,
                from: Some(c.installed()),
                to: c.installed(),
                signature: c.meta.signature.clone(),
                smoke: c.meta.smoke.clone(),
            });
        }
        if args.version.is_none()
            && VersionKey::from_version(&version) < VersionKey::from_version(&have.version)
        {
            return Err(Error::CorePackageNotFound(format!(
                "la release oficial más reciente da {}, más antigua que la instalada ({}): usa --version {tag} para forzarla o `core rollback`",
                display_version(&version),
                display_version(&have.version)
            )));
        }
    }

    // Un tag que Crewdeck no ha probado no tiene commit anclado: el zip del código solo se protege
    // con TLS y con el SHA256SUMS del mismo release. Se exige confirmación expresa por tag.
    let untested = series.tested_commit(&tag).is_none();
    if untested
        && args
            .allow_untested_tag
            .as_deref()
            .map(tag_from_arg)
            .as_deref()
            != Some(tag.as_str())
    {
        return Err(Error::CoreIncompatible(format!(
            "tag no probado: {tag}; origen GitHub por TLS sin verificación de código; usa --allow-untested-tag {tag} o espera a que se pruebe"
        )));
    }

    let bin_name = binaries_name(sfx);
    for need in [bin_name.as_str(), "SHA256SUMS"] {
        if !origin.has_asset(need) {
            return Err(Error::CorePackageNotFound(format!(
                "la release {tag} no tiene {need}: no hay binarios para macOS-{}",
                env.platform.arch
            )));
        }
    }

    std::fs::create_dir_all(env.staging()).map_err(|e| io_err(&env.staging(), e))?;
    let stg = TempDir::new_in(&env.staging(), &format!("{version}-"))?;

    // Descarga y SHA256 de cada pieza.
    let sums = Sums::parse(&origin.get("SHA256SUMS", SMALL_LIMIT)?)?;
    let bin_path = stg.path().join("binaries.tar.gz");
    let (bin_sha, bin_size) = origin.download(&bin_name, &bin_path, BINARIES_LIMIT)?;
    sums.check(&bin_name, &bin_sha)?;
    let zip_path = stg.path().join("source.zip");
    let (zip_sha, zip_size) = origin.download(ZIPBALL, &zip_path, ZIP_LIMIT)?;
    if !is_sha256(&zip_sha) {
        return Err(integrity("SHA256 del zip del código"));
    }

    // Código fuente: extraer, anclar al commit y a la versión, y parchear.
    let work = stg.path().join("work");
    let code = work.join("code");
    std::fs::create_dir_all(&code).map_err(|e| io_err(&code, e))?;
    let commit = extract_zip(&zip_path, &code)?;
    if let Some(known) = series.tested_commit(&tag) {
        if known != commit {
            return Err(integrity(format!(
                "el tag {tag} apunta ahora al commit {commit} y Crewdeck lo probó con {known}: no se instala (¿tag movido?)"
            )));
        }
    }
    let declared = declared_version(&code.join("mole"));
    if declared.as_deref() != Some(upstream_ver.as_str()) {
        return Err(integrity(format!(
            "el script `mole` dice la versión {} y la release es {upstream_ver}",
            declared.as_deref().unwrap_or("desconocida")
        )));
    }
    patches::apply(series, &code, &upstream_ver)?;

    // Árbol final: lo que instala el paquete propio, más los binarios oficiales.
    let root_name = format!("mole-{version}-{}-{}", env.platform.os, env.platform.arch);
    let out = stg.path().join("out");
    let staged = out.join(&root_name);
    std::fs::create_dir_all(&staged).map_err(|e| io_err(&staged, e))?;
    for k in KEPT {
        let from = code.join(k);
        match std::fs::symlink_metadata(&from) {
            Ok(m) if m.is_dir() => copy_tree(&from, &staged.join(k))?,
            Ok(m) if m.is_file() => {
                copy_tree_file(&from, &staged.join(k), m.permissions().mode() & 0o111 != 0)?
            }
            _ => return Err(integrity(format!("el código de la release no tiene `{k}`"))),
        }
    }
    let bins = work.join("bins");
    std::fs::create_dir_all(&bins).map_err(|e| io_err(&bins, e))?;
    let (analyze, status) = extract_binaries(&bin_path, &bins, sfx)?;
    std::fs::create_dir_all(staged.join("bin")).map_err(|e| io_err(&staged, e))?;
    for (from, to) in [(analyze, "bin/analyze-go"), (status, "bin/status-go")] {
        copy_tree_file(&from, &staged.join(to), true)?;
    }
    std::fs::write(
        staged.join("CREWDECK-NOTICE.md"),
        notice(&tag, &commit, series),
    )
    .map_err(|e| io_err(&staged, e))?;
    std::fs::set_permissions(
        staged.join("CREWDECK-NOTICE.md"),
        std::fs::Permissions::from_mode(0o644),
    )
    .map_err(|e| io_err(&staged, e))?;

    let mut files = Vec::new();
    list_files(&staged, "", &mut files)?;
    let manifest = Manifest {
        format: FORMAT,
        name: "mole".to_string(),
        version: version.clone(),
        os: env.platform.os.clone(),
        arch: env.platform.arch.clone(),
        mole: MoleInfo {
            upstream: "https://github.com/tw93/Mole".to_string(),
            version: upstream_ver.clone(),
            git_ref: tag.clone(),
            commit,
            tagged: true,
        },
        build_rev: series.level,
        patches: series
            .patches
            .iter()
            .map(|p| Patch {
                name: p.name.clone(),
                sha256: p.sha256.clone(),
            })
            .collect(),
        schema_compat: SchemaCompat { min: 1, max: None },
        min_crewdeck: series.min_crewdeck.clone(),
        archive: Archive {
            name: format!("Mole-{tag}-source.zip"),
            sha256: zip_sha.clone(),
            size: zip_size,
        },
        root: root_name,
        entrypoint: "mo".to_string(),
        files,
        built_at: now_iso(),
        upstream: Some(UpstreamInfo {
            source: source::UPSTREAM.to_string(),
            tag: tag.clone(),
            patch_level: series.level,
            patched_by: CREWDECK_VERSION.to_string(),
            assets: vec![
                UpstreamAsset {
                    name: bin_name,
                    sha256: bin_sha,
                    size: bin_size,
                    listed: true,
                },
                UpstreamAsset {
                    name: format!("Mole-{tag}-source.zip"),
                    sha256: zip_sha,
                    size: zip_size,
                    listed: false,
                },
            ],
        }),
    };
    // Mismas reglas que un paquete: contrato, versión de crewdeck y parches obligatorios.
    manifest.check_compat(&env.platform, SCHEMA_VERSION, CREWDECK_VERSION)?;
    manifest.check_patches()?;
    let meta = InstalledMeta {
        installed_at: now_iso(),
        signature: "unsigned".to_string(),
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
            deep: true,
            isolate: untested,
        },
    )
}

fn copy_tree_file(from: &Path, to: &Path, exec: bool) -> Result<(), Error> {
    std::fs::copy(from, to).map_err(|e| io_err(to, e))?;
    std::fs::set_permissions(
        to,
        std::fs::Permissions::from_mode(if exec { 0o755 } else { 0o644 }),
    )
    .map_err(|e| io_err(to, e))
}

/// Como `update`, pero tomando el bloqueo y limpiando el staging: para quien no pasa por
/// `install::update` (las pruebas, con una serie de parches propia).
pub fn update_locked(
    env: &Env,
    src: &Source,
    args: &CoreArgs,
    series: &Series,
) -> Result<CoreUpdate, Error> {
    let _lock = Lock::acquire(env)?;
    let _ = std::fs::remove_dir_all(env.staging());
    update(env, src, args, series)
}
