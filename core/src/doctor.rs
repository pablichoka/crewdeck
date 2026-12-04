//! `crewdeck doctor` (12.9). Solo lectura: no repara ni descarga salvo `--online`. Cada
//! comprobación llama a funciones que ya existen (`pkg`, `backend`); aquí no hay lógica propia
//! de verificación.

use crate::backend::{mole, nosudo};
use crate::config::Config;
use crate::contract::{Check, CheckStatus, DoctorReport, Platform, SCHEMA_VERSION};
use crate::error::Error;
use crate::pkg::install::CREWDECK_VERSION;
use crate::pkg::{self, smoke, source, status, verify, Env, Tree};
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};

fn check(id: &str, status: CheckStatus, detail: impl Into<String>, hint: Option<&str>) -> Check {
    Check {
        id: id.to_string(),
        status,
        detail: Some(detail.into()),
        hint: hint.map(str::to_string),
    }
}

fn ok(id: &str, detail: impl Into<String>) -> Check {
    check(id, CheckStatus::Ok, detail, None)
}

fn warn(id: &str, detail: impl Into<String>, hint: Option<&str>) -> Check {
    check(id, CheckStatus::Warn, detail, hint)
}

fn skipped(id: &str, why: &str) -> Check {
    check(id, CheckStatus::Skipped, why, None)
}

fn error(id: &str, e: impl std::fmt::Display, hint: &str) -> Check {
    check(id, CheckStatus::Error, e.to_string(), Some(hint))
}

const REINSTALL: &str = "crewdeck core update --reinstall";
const INSTALL: &str = "crewdeck core update --from <origen>";

/// Herramientas que Mole necesita en la máquina (docs/recon/mole-linux.md §5 y
/// mole-macos.md). Las opcionales (`sqlite3`, `fontconfig`, gestores de paquetes…) solo cambian
/// lo que `clean` y `optimize` ven y no se exigen.
fn needed_tools(platform: &Platform) -> &'static [&'static str] {
    if platform.os == "macos" {
        &[
            "bash",
            "perl",
            "bc",
            "plutil",
            "mdls",
            "system_profiler",
            "lsof",
            "osascript",
        ]
    } else {
        &[
            "bash", "cat", "date", "df", "du", "head", "id", "mktemp", "readlink", "rm", "sort",
            "stat", "timeout", "tr", "cut", "dirname", "find", "xargs", "grep", "sed", "awk",
            "findmnt", "lsblk", "getent", "pgrep",
        ]
    }
}

fn on_path(tool: &str) -> bool {
    std::env::var_os("PATH").is_some_and(|p| {
        std::env::split_paths(&p).any(|d| {
            std::fs::metadata(d.join(tool))
                .is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
        })
    })
}

/// El primer fichero de `dir` que no es de `euid` (p. ej. creado por un `sudo` pasado).
fn foreign_file(dir: &Path, euid: u32) -> Option<PathBuf> {
    for e in std::fs::read_dir(dir).ok()?.flatten() {
        let path = e.path();
        let meta = std::fs::symlink_metadata(&path).ok()?;
        if meta.uid() != euid {
            return Some(path);
        }
        if meta.is_dir() {
            if let Some(p) = foreign_file(&path, euid) {
                return Some(p);
            }
        }
    }
    None
}

/// Sonda del Acceso Completo al Disco desde ESTE proceso: si la app (proceso responsable) lo tiene, el
/// ayudante lo hereda y aquí sale `ok`. Solo existe en macOS.
fn disk_access_check(env: &Env) -> Check {
    use crate::access::{probe_disk_access, DiskAccess};
    if env.platform.os != "macos" {
        return skipped("full_disk_access", "solo existe en macOS");
    }
    let Some(home) = env.home.as_deref() else {
        return skipped("full_disk_access", "sin carpeta personal");
    };
    match probe_disk_access(home) {
        DiskAccess::Granted => ok("full_disk_access", "concedido a este proceso"),
        DiskAccess::Denied => warn(
            "full_disk_access",
            "denegado a este proceso: los análisis saldrán incompletos",
            Some("Ajustes del Sistema → Privacidad y seguridad → Acceso total al disco: concédelo a Crewdeck (o a tu terminal)"),
        ),
        DiskAccess::Unknown => skipped("full_disk_access", "no hay carpeta protegida que probar"),
    }
}

fn data_dir_check(env: &Env) -> Check {
    let id = "data_dir";
    let d = &env.datos;
    let Ok(meta) = std::fs::metadata(d) else {
        return ok(id, format!("{} no existe todavía", d.display()));
    };
    if meta.mode() & 0o022 != 0 {
        return error(
            id,
            format!("{} es escribible por grupo u otros", d.display()),
            &format!("chmod go-w {}", d.display()),
        );
    }
    if let Some(p) = foreign_file(d, env.euid) {
        return error(
            id,
            format!("{} no es de tu usuario", p.display()),
            "devuelve la propiedad con chown (como su dueño) o borra el fichero",
        );
    }
    if std::fs::read_dir(env.staging()).is_ok_and(|mut r| r.next().is_some()) {
        return warn(
            id,
            format!(
                "restos de una operación cortada en {}",
                env.staging().display()
            ),
            Some("el siguiente `crewdeck core update` los borra"),
        );
    }
    ok(id, d.display().to_string())
}

/// ¿`mo` está dentro del árbol al que apunta `<datos>/current`? (rutas canónicas)
fn in_current(env: &Env, mo: &Path) -> bool {
    let (Ok(cur), Ok(mo)) = (env.datos.join("current").canonicalize(), mo.canonicalize()) else {
        return false;
    };
    mo.starts_with(cur)
}

pub fn run(cfg: &Config, online: bool, from: Option<&str>) -> Result<DoctorReport, Error> {
    run_with(&Env::from_process()?, cfg, online, from)
}

/// `run` con el entorno explícito (los tests no tocan el del proceso).
pub fn run_with(
    env: &Env,
    cfg: &Config,
    online: bool,
    from: Option<&str>,
) -> Result<DoctorReport, Error> {
    let mut c = vec![
        ok(
            "crewdeck_version",
            format!(
                "crewdeck {CREWDECK_VERSION}, contrato {SCHEMA_VERSION}, {}-{}",
                env.platform.os, env.platform.arch
            ),
        ),
        ok("config", "configuración válida"),
        data_dir_check(env),
    ];

    let located = mole::locate_with(
        env.mole_env.clone(),
        cfg.mole_path.as_deref(),
        Some(&env.datos),
    );
    let external = matches!(&located, Ok(l)
        if l.source != mole::MoSource::Current && !l.path.starts_with(&env.datos));
    // El `mo` realmente ejecutado debe vivir en el árbol `current`: otro árbol de <datos> no está
    // cubierto por la verificación de `current`.
    let foreign = matches!(&located, Ok(l) if !external && !in_current(env, &l.path));
    c.push(match &located {
        Ok(l) if foreign => warn(
            "mole_located",
            format!(
                "`mo` sale de {}, que no es el árbol `current`: no se ejecuta",
                l.path.display()
            ),
            Some("quita CREWDECK_MOLE o `mole_path` para usar el Mole instalado por crewdeck"),
        ),
        Ok(l) if external => warn(
            "mole_located",
            format!(
                "`mo` sale de {} (fuera de <datos>): se omiten las comprobaciones de paquete",
                l.path.display()
            ),
            Some("quita CREWDECK_MOLE o `mole_path` para usar el Mole instalado por crewdeck"),
        ),
        Ok(l) => ok("mole_located", l.path.display().to_string()),
        Err(e) => error("mole_located", e, INSTALL),
    });

    // Regla 5: se verifica el árbol `current` antes de ejecutar nada de él.
    let current = if external {
        None
    } else {
        pkg::read_tree(env, "current").ok().flatten()
    };
    let integrity = current
        .as_ref()
        .map(|t| verify::verify_tree(&t.dir, &t.meta.manifest));
    let trusted = external || matches!(integrity, Some(Ok(_)));

    package_checks(env, external, integrity, &mut c);

    c.push(if nosudo::is_intact(&env.datos) {
        ok(
            "nosudo_shim",
            nosudo::path(&env.datos).display().to_string(),
        )
    } else {
        error(
            "nosudo_shim",
            format!("falta o ha cambiado {}", nosudo::path(&env.datos).display()),
            REINSTALL,
        )
    });

    let tree = current.filter(|_| trusted);
    c.push(match &tree {
        Some(t) => match smoke::probe_nosudo(&t.dir, &t.meta.manifest) {
            Ok(()) => ok(
                "nosudo_probe",
                "`mo --version` y `status --json` sin llamar a sudo",
            ),
            Err(e) => error("nosudo_probe", e, REINSTALL),
        },
        None => skipped("nosudo_probe", "sin paquete de crewdeck que probar"),
    });
    c.push(match &tree {
        Some(t) => match smoke::check_update_guard(&t.dir, &t.meta.manifest) {
            Ok(()) => ok(
                "mo_update_guard",
                "`mo update` queda bloqueado en este árbol",
            ),
            Err(e) => error("mo_update_guard", e, REINSTALL),
        },
        None => skipped("mo_update_guard", "sin paquete de crewdeck que mirar"),
    });
    // P-08: sin el `sudo` falso intacto no se ejecuta `mo`; y un árbol sin verificar tampoco.
    c.push(match &located {
        Ok(_) if !nosudo::is_intact(&env.datos) => skipped(
            "status_contract",
            "sin el `sudo` falso intacto (nosudo_shim)",
        ),
        Ok(_) if foreign => skipped(
            "status_contract",
            "el `mo` no es el del árbol `current` verificado",
        ),
        Ok(_) if !external && !trusted => {
            skipped("status_contract", "el paquete no pasa la verificación")
        }
        Ok(l) => match mole::status_json(&l.path, &nosudo::dir(&env.datos)) {
            Ok(s) => ok(
                "status_contract",
                format!("`status --json` válido ({})", s.host),
            ),
            Err(e) => error("status_contract", e, REINSTALL),
        },
        Err(_) => skipped("status_contract", "sin `mo`"),
    });

    let missing: Vec<&str> = needed_tools(&env.platform)
        .iter()
        .copied()
        .filter(|t| !on_path(t))
        .collect();
    c.push(if missing.is_empty() {
        ok("system_deps", "herramientas necesarias presentes")
    } else {
        error(
            "system_deps",
            format!("faltan: {}", missing.join(", ")),
            "instálalas con el gestor de paquetes (en Debian, `procps` trae pgrep)",
        )
    });

    c.push(disk_access_check(env));

    c.push(match source::load_token(env) {
        Ok(None) => skipped("github_token", "sin token (repositorio público)"),
        Ok(Some((_, source::TokenOrigin::Env))) => {
            ok("github_token", "presente (variable CREWDECK_GITHUB_TOKEN)")
        }
        Ok(Some((_, source::TokenOrigin::File(p)))) => ok(
            "github_token",
            format!("presente ({}, permisos correctos)", p.display()),
        ),
        Err(e) => error(
            "github_token",
            e,
            "chmod 600 ~/.config/crewdeck/github-token",
        ),
    });

    c.push(update_available(env, cfg, online, from, tree.as_ref()));
    Ok(DoctorReport::from_checks(c))
}

/// De `core_manifest` a `core_previous`: lo que dicen los árboles de `current` y `previous`.
fn package_checks(
    env: &Env,
    external: bool,
    integrity: Option<Result<usize, Error>>,
    c: &mut Vec<Check>,
) {
    const REST: [&str; 4] = [
        "core_integrity",
        "core_patches",
        "core_compat",
        "core_signature",
    ];
    if external {
        c.push(skipped("core_manifest", "`mo` externo a <datos>"));
        c.extend(REST.iter().map(|id| skipped(id, "`mo` externo a <datos>")));
        c.push(skipped("core_previous", "`mo` externo a <datos>"));
        return;
    }
    let tree = match pkg::read_tree(env, "current") {
        Ok(Some(t)) => t,
        other => {
            let (first, why) = match other {
                Ok(_) => (
                    error(
                        "core_manifest",
                        format!("no hay Mole instalado en {}", env.link("current").display()),
                        INSTALL,
                    ),
                    "sin paquete instalado",
                ),
                Err(e) => (
                    error("core_manifest", e, REINSTALL),
                    "sin manifiesto legible",
                ),
            };
            c.push(first);
            c.extend(REST.iter().map(|id| skipped(id, why)));
            c.push(previous_check(env));
            return;
        }
    };
    let m = &tree.meta.manifest;
    let integrity = integrity.unwrap_or_else(|| verify::verify_tree(&tree.dir, m));
    c.push(manifest_check(env, &tree, integrity.is_ok()));
    c.push(match integrity {
        Ok(n) => ok("core_integrity", format!("{n} ficheros verificados")),
        Err(e) => error("core_integrity", e, REINSTALL),
    });
    c.push(match m.check_patches() {
        Ok(()) => ok(
            "core_patches",
            m.patches
                .iter()
                .map(|p| p.name.as_str())
                .collect::<Vec<_>>()
                .join(", "),
        ),
        Err(e) => error("core_patches", e, REINSTALL),
    });
    c.push(
        match m.check_compat(&env.platform, SCHEMA_VERSION, CREWDECK_VERSION) {
            Ok(()) => ok(
                "core_compat",
                format!(
                    "contrato {}..{}, crewdeck >= {}",
                    m.schema_compat.min,
                    m.schema_compat
                        .max
                        .map_or("sin tope".to_string(), |x| x.to_string()),
                    m.min_crewdeck
                ),
            ),
            Err(e) => error("core_compat", e, "actualiza crewdeck con install.sh"),
        },
    );
    c.push(if tree.meta.signature == "verified" {
        ok("core_signature", "firma verificada al instalar")
    } else {
        warn(
            "core_signature",
            "instalado sin firma",
            Some("usa un crewdeck con clave pública y un origen firmado"),
        )
    });
    c.push(previous_check(env));
}

fn manifest_check(env: &Env, tree: &Tree, verified: bool) -> Check {
    let m = &tree.meta.manifest;
    if m.os != env.platform.os || m.arch != env.platform.arch {
        return error(
            "core_manifest",
            format!(
                "el paquete es {}-{} y esta máquina {}-{}",
                m.os, m.arch, env.platform.os, env.platform.arch
            ),
            INSTALL,
        );
    }
    if !verified {
    } else if let Some(u) = &tree.meta.manifest.upstream {
        // La release oficial de Mole no tiene firma minisign: SHA256 de cada pieza contra su
        // `SHA256SUMS` y parches de Crewdeck aplicados y probados en esta máquina.
        ok(
            "core_signature",
            format!(
                "release oficial {} ({}), SHA256 verificado, sin firma minisign; parches de Crewdeck nivel cd{}",
                u.tag, u.source, u.patch_level
            ),
        )
        return error(
            "core_manifest",
            "no se ejecuta `mo --version`: el árbol no pasa la verificación",
            REINSTALL,
        );
    }
    match smoke::Recorder::new().and_then(|r| smoke::check_version(&tree.dir, m, &r)) {
        Ok(()) => ok(
            "core_manifest",
            format!(
                "{} (Mole {}, {})",
                m.version,
                m.mole.version,
                m.mole.commit.chars().take(7).collect::<String>()
            ),
        ),
        Err(e) => error("core_manifest", e, REINSTALL),
    }
}

fn previous_check(env: &Env) -> Check {
    match pkg::read_tree(env, "previous") {
        Ok(None) => ok("core_previous", "sin versión anterior (primera instalación)"),
        Ok(Some(p)) => match verify::verify_tree(&p.dir, &p.meta.manifest) {
            Ok(n) => ok(
                "core_previous",
                format!("{}, {n} ficheros verificados", p.meta.manifest.version),
            ),
            Err(e) => warn(
                "core_previous",
                e.to_string(),
                Some("`core rollback` no la aceptaría; reinstala esa versión con --version si la necesitas"),
            ),
        },
        Err(e) => warn("core_previous", e.to_string(), None),
    }
}

fn update_available(
    env: &Env,
    cfg: &Config,
    online: bool,
    from: Option<&str>,
    tree: Option<&Tree>,
) -> Check {
    let id = "core_update_available";
    if !online {
        return skipped(id, "sin --online no se consulta el origen");
    }
    let hint = Some("revisa el origen (--from o `core_source`)");
    let src = match source::resolve(env, cfg, from) {
        Ok(Some(s)) => s,
        Ok(None) => return warn(id, "no hay origen configurado", hint),
        Err(e) => return warn(id, e.to_string(), hint),
    };
    match status::try_available(env, &src, tree.map(|t| &t.meta.manifest)) {
        Ok(a) if a.newer == Some(true) => warn(
            id,
            format!(
                "hay una versión más nueva: {}{}",
                a.version.unwrap_or_default(),
                if a.compatible == Some(false) {
                    " (no es compatible con este crewdeck)"
                } else {
                    ""
                }
            ),
            Some("crewdeck core update"),
        ),
        Ok(a) => ok(id, format!("al día ({})", a.version.unwrap_or_default())),
        Err(e) => warn(id, e.to_string(), hint),
    }
}

/// Entrada del CLI. `doctor` existe para diagnosticar, así que no aborta con una config inválida
/// (contracts/v1.md §8): la comprobación `config` sale `error` con el motivo y el resto corre con
/// los valores por defecto.
pub fn run_loaded(
    loaded: Result<Config, Error>,
    online: bool,
    from: Option<&str>,
) -> Result<DoctorReport, Error> {
    let e = match loaded {
        Ok(cfg) => return run(&cfg, online, from),
        Err(e) => e,
    };
    let mut checks: Vec<Check> = run(&Config::default(), online, from)?
        .checks
        .into_iter()
        .filter(|c| c.id != "config")
        .collect();
    let bad = Check {
        id: "config".to_string(),
        status: CheckStatus::Error,
        detail: Some(e.to_string()),
        hint: Some("corrige o borra el fichero de configuración".to_string()),
    };
    checks.insert(checks.len().min(1), bad);
    Ok(DoctorReport::from_checks(checks))
}

/// 0 todo `ok` o `skipped`; 8 algún `warn` y ningún `error`; 9 algún `error`.
pub fn exit_code(report: &DoctorReport) -> i32 {
    let any = |s| report.checks.iter().any(|c| c.status == s);
    if any(CheckStatus::Error) {
        9
    } else if any(CheckStatus::Warn) {
        8
    } else {
        0
    }
}
