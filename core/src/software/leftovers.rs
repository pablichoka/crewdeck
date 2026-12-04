//! Resolución de la app y búsqueda de restos candidatos (solo lectura).
//!
//! Ubicaciones que cubre (siempre bajo `~/Library`; la lista parte de `find_app_files` de Mole
//! 1.75, `lib/core/app_protection.sh`, recortada a coincidencias seguras por id o nombre):
//! Containers, Group Containers, Preferences (+ `ByHost`), Caches, Application Support, Saved
//! Application State, HTTPStorages, WebKit, Logs, LaunchAgents, Application Scripts, Cookies y
//! Autosave Information. No cubre: nada fuera de `~/Library` (`/Library`, `/private/var`, kexts,
//! LaunchDaemons: exigen administrador), plugins por nombre (Audio, Internet Plug-Ins…), ni los
//! patrones de Mole para apps concretas (Steam, JetBrains, VS Code…).

use super::{
    plist, size_of, AppSummary, Cask, Confidence, Excluded, Leftover, LeftoversReport, Locations,
    Receipt,
};
use crate::error::Error;
use std::collections::{BTreeMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::OnceLock;

const LEFTOVERS_DATA: &str = include_str!("../../data/leftovers.toml");

/// Nombres genéricos de `core/data/leftovers.toml` (única fuente; ver su cabecera).
fn generic_names() -> &'static HashSet<String> {
    static SET: OnceLock<HashSet<String>> = OnceLock::new();
    SET.get_or_init(|| {
        #[derive(serde::Deserialize)]
        struct Data {
            generic_names: Vec<String>,
        }
        // El fichero va compilado dentro: `tests::generic_names_load` caza un fichero roto.
        toml::from_str::<Data>(LEFTOVERS_DATA)
            .map(|d| {
                d.generic_names
                    .into_iter()
                    .map(|n| n.to_ascii_lowercase())
                    .collect()
            })
            .unwrap_or_default()
    })
}

#[cfg(test)]
pub(super) fn generic_names_for_tests() -> &'static HashSet<String> {
    generic_names()
}

#[derive(Debug, Clone)]
pub struct AppInfo {
    pub path: PathBuf,
    pub bundle_id: String,
    /// Nombre del fichero sin `.app`.
    pub name: String,
    /// `name` más `CFBundleName`/`CFBundleDisplayName` (sin repetidos).
    pub names: Vec<String>,
}

fn is_apple(name: &str) -> bool {
    name.to_ascii_lowercase().starts_with("com.apple.")
}

fn canon(p: &Path) -> PathBuf {
    fs::canonicalize(p).unwrap_or_else(|_| p.to_path_buf())
}

/// `path` debe ser un `.app` real (no enlace) directamente en una carpeta de apps permitida o en
/// una subcarpeta suya. Nunca `/System`.
fn check_location(loc: &Locations, path: &Path) -> Result<(), Error> {
    let shown = path.display();
    if path.extension().and_then(|e| e.to_str()) != Some("app") {
        return Err(Error::Usage(format!("{shown}: no es un paquete .app")));
    }
    let meta = fs::symlink_metadata(path)
        .map_err(|_| Error::AppNotFound(format!("{shown}: no existe")))?;
    if meta.file_type().is_symlink() || !meta.is_dir() {
        return Err(Error::AppProtected(format!(
            "{shown}: es un enlace o no es un directorio"
        )));
    }
    let real = canon(path);
    if real.starts_with("/System") {
        return Err(Error::AppProtected(format!(
            "{shown}: las apps del sistema no se desinstalan"
        )));
    }
    let parent = real.parent().map(Path::to_path_buf).unwrap_or_default();
    let ok =
        loc.app_roots.iter().map(|r| canon(r)).any(|root| {
            parent == root || (parent.parent() == Some(root.as_path()) && parent.is_dir())
        });
    if ok {
        Ok(())
    } else {
        Err(Error::AppProtected(format!(
            "{shown}: fuera de las carpetas de aplicaciones permitidas"
        )))
    }
}

fn read_app(path: &Path) -> Result<AppInfo, Error> {
    let info = plist::read(path)?;
    let id = info.bundle_id.ok_or_else(|| {
        Error::Usage(format!(
            "{}: Info.plist sin CFBundleIdentifier",
            path.display()
        ))
    })?;
    let valid = id.len() >= 5
        && id.split('.').count() >= 2
        && id.split('.').all(|s| !s.is_empty())
        && id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'));
    if !valid {
        return Err(Error::Usage(format!(
            "{}: bundle id no válido ({id})",
            path.display()
        )));
    }
    let stem = path
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    let mut names = vec![stem.clone()];
    for n in info.names {
        if !names.iter().any(|x| x.eq_ignore_ascii_case(&n)) {
            names.push(n);
        }
    }
    Ok(AppInfo {
        path: path.to_path_buf(),
        bundle_id: id,
        name: stem,
        names,
    })
}

/// `arg` es una ruta (contiene `/` o termina en `.app`) o un bundle id.
pub fn resolve_app(loc: &Locations, arg: &str) -> Result<AppInfo, Error> {
    let app = if arg.contains('/') || arg.ends_with(".app") {
        let path = PathBuf::from(arg);
        if !path.is_absolute() {
            return Err(Error::Usage(format!("{arg}: la ruta debe ser absoluta")));
        }
        check_location(loc, &path)?;
        read_app(&path)?
    } else {
        find_by_bundle_id(loc, arg)?
    };
    if is_apple(&app.bundle_id) {
        return Err(Error::AppProtected(format!(
            "{}: las apps de Apple (com.apple.*) no se desinstalan",
            app.bundle_id
        )));
    }
    Ok(app)
}

fn find_by_bundle_id(loc: &Locations, id: &str) -> Result<AppInfo, Error> {
    for root in &loc.app_roots {
        let mut dirs = vec![root.clone()];
        if let Ok(rd) = fs::read_dir(root) {
            let mut subs: Vec<PathBuf> = rd
                .flatten()
                .filter(|e| e.path().extension().is_none_or(|x| x != "app"))
                .filter(|e| e.file_type().is_ok_and(|t| t.is_dir()))
                .map(|e| e.path())
                .collect();
            subs.sort();
            dirs.extend(subs);
        }
        for dir in dirs {
            let Ok(rd) = fs::read_dir(&dir) else { continue };
            let mut apps: Vec<PathBuf> = rd
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.extension().is_some_and(|x| x == "app"))
                .collect();
            apps.sort();
            for p in apps {
                if check_location(loc, &p).is_err() {
                    continue;
                }
                if let Ok(a) = read_app(&p) {
                    if a.bundle_id.eq_ignore_ascii_case(id) {
                        return Ok(a);
                    }
                }
            }
        }
    }
    Err(Error::AppNotFound(format!(
        "no hay ninguna app instalada con el bundle id {id}"
    )))
}

/// ¿Hay algún proceso que ejecute algo de dentro del `.app`? (`ps`, solo lectura). Si `ps` falla,
/// error: ante la duda no se desinstala.
pub fn is_running(app: &Path) -> Result<bool, Error> {
    let out = Command::new("ps")
        .args(["-axo", "command="])
        .output()
        .map_err(|e| Error::Internal(format!("ps: {e}")))?;
    if !out.status.success() {
        return Err(Error::Internal(
            "ps falló: no se puede saber si la app está en ejecución".to_string(),
        ));
    }
    let text = String::from_utf8_lossy(&out.stdout);
    let mut needles = vec![format!("{}/Contents/", app.display())];
    let real = canon(app);
    if real != app {
        needles.push(format!("{}/Contents/", real.display()));
    }
    Ok(text.lines().any(|l| needles.iter().any(|n| l.contains(n))))
}

/// Datos de la app ya en minúsculas (macOS no distingue mayúsculas en nombres de fichero).
pub(super) struct Matcher {
    pub(super) id: String,
    pub(super) names: Vec<String>,
    pub(super) vendor: Option<String>,
}

pub(super) type Rule = fn(&str, &Matcher) -> Option<Confidence>;

/// Frontera tras el bundle id. El resto del nombre vale solo si está vacío o es `.` seguido de
/// uno o más componentes (`[a-z0-9_-]+`, separados por `.`): `.plist`, `.savedstate`, `.helper`,
/// `.widget`… Un componente tras un punto es la jerarquía DNS inversa del propio bundle
/// (`com.acme.foo.helper` cuelga de `com.acme.foo`). Cualquier otro carácter pegado al id
/// (`com.acme.foo2`, `com.acme.foox`, `com.acme.foo-pro`, `com.acme.foo_pro`) es OTRO id.
fn bounded(rest: &str) -> bool {
    match rest.strip_prefix('.') {
        None => rest.is_empty(),
        Some(c) => c.split('.').all(|s| {
            !s.is_empty()
                && s.chars()
                    .all(|ch| ch.is_ascii_alphanumeric() || matches!(ch, '-' | '_'))
        }),
    }
}

fn id_or_dotted(n: &str, m: &Matcher) -> bool {
    n.strip_prefix(m.id.as_str()).is_some_and(bounded)
}

fn exact_id(n: &str, m: &Matcher) -> Option<Confidence> {
    (n == m.id).then_some(Confidence::Exacta)
}
fn exact_prefix(n: &str, m: &Matcher) -> Option<Confidence> {
    id_or_dotted(n, m).then_some(Confidence::Exacta)
}
fn exact_plist(n: &str, m: &Matcher) -> Option<Confidence> {
    let stem = n.strip_suffix(".plist")?;
    id_or_dotted(stem, m).then_some(Confidence::Exacta)
}
/// Group Containers: `<id>…`, `group.<id>…` o `<TEAMID>.<id>…`: como mucho UN componente
/// alfanumérico delante del id y la misma frontera detrás.
fn exact_group(n: &str, m: &Matcher) -> Option<Confidence> {
    let hit = id_or_dotted(n, m)
        || n.split_once('.').is_some_and(|(lead, rest)| {
            !lead.is_empty()
                && lead.chars().all(|c| c.is_ascii_alphanumeric())
                && id_or_dotted(rest, m)
        });
    hit.then_some(Confidence::Exacta)
}
fn exact_state(n: &str, m: &Matcher) -> Option<Confidence> {
    (n == format!("{}.savedstate", m.id)).then_some(Confidence::Exacta)
}
fn exact_cookies(n: &str, m: &Matcher) -> Option<Confidence> {
    (n == format!("{}.binarycookies", m.id)).then_some(Confidence::Exacta)
}
/// LaunchAgents: `<id>[.componente…].plist`, misma frontera que el resto.
fn exact_agent(n: &str, m: &Matcher) -> Option<Confidence> {
    exact_plist(n, m)
}

/// `probable` si el nombre completo de la app identifica la carpeta; `compartido` si es un
/// nombre genérico (`generic_names`): no identifica a la app y nunca se preselecciona.
fn named(n: &str) -> Confidence {
    if generic_names().contains(n) {
        Confidence::Compartido
    } else {
        Confidence::Probable
    }
}

/// Por nombre: el nombre completo de la app como nombre exacto de carpeta; compartido si es el
/// del proveedor.
fn by_name(n: &str, m: &Matcher) -> Option<Confidence> {
    if m.names.iter().any(|x| x.len() >= 3 && n == x) {
        Some(named(n))
    } else if m.vendor.as_deref() == Some(n) {
        Some(Confidence::Compartido)
    } else {
        None
    }
}
/// `<Nombre>.<UUID>.plist` (ByHost): el nombre completo y un único componente detrás.
fn by_name_plist(n: &str, m: &Matcher) -> Option<Confidence> {
    let stem = n.strip_suffix(".plist")?;
    m.names.iter().find_map(|x| {
        let rest = stem.strip_prefix(x.as_str())?.strip_prefix('.')?;
        (x.len() >= 3 && !rest.is_empty() && !rest.contains('.')).then(|| named(x))
    })
}

fn support(n: &str, m: &Matcher) -> Option<Confidence> {
    exact_id(n, m).or_else(|| by_name(n, m))
}
fn prefixed_or_name(n: &str, m: &Matcher) -> Option<Confidence> {
    exact_prefix(n, m).or_else(|| by_name(n, m))
}
fn byhost(n: &str, m: &Matcher) -> Option<Confidence> {
    exact_plist(n, m).or_else(|| by_name_plist(n, m))
}

pub(super) struct Dir {
    pub(super) rel: &'static str,
    pub(super) category: &'static str,
    pub(super) rule: Rule,
}

const fn dir(rel: &'static str, category: &'static str, rule: Rule) -> Dir {
    Dir {
        rel,
        category,
        rule,
    }
}

pub(super) const DIRS: [Dir; 14] = [
    dir("Containers", "containers", exact_prefix),
    dir("Group Containers", "group_containers", exact_group),
    dir("Preferences", "preferences", exact_plist),
    dir("Preferences/ByHost", "preferences", byhost),
    dir("Caches", "caches", prefixed_or_name),
    dir("Application Support", "application_support", support),
    dir("Saved Application State", "saved_state", exact_state),
    dir("HTTPStorages", "http_storages", exact_prefix),
    dir("WebKit", "webkit", exact_id),
    dir("Logs", "logs", prefixed_or_name),
    dir("LaunchAgents", "launch_agents", exact_agent),
    dir("Application Scripts", "application_scripts", exact_prefix),
    dir("Cookies", "cookies", exact_cookies),
    dir("Autosave Information", "autosave", exact_id),
];

/// Segmento de proveedor del bundle id (`com.google.Chrome` → `google`), si sirve de nombre.
fn vendor_of(id: &str) -> Option<String> {
    let v = id.split('.').nth(1)?.to_ascii_lowercase();
    (v.len() >= 3 && v != "apple").then_some(v)
}

pub fn leftovers(loc: &Locations, app: &AppInfo) -> Result<LeftoversReport, Error> {
    let lib = loc.library();
    let lib_real = canon(&lib);
    let m = Matcher {
        id: app.bundle_id.to_ascii_lowercase(),
        names: app.names.iter().map(|n| n.to_ascii_lowercase()).collect(),
        vendor: vendor_of(&app.bundle_id),
    };
    let mut found: BTreeMap<PathBuf, Leftover> = BTreeMap::new();
    let mut excluded = Vec::new();
    for d in &DIRS {
        let dir = lib.join(d.rel);
        if fs::symlink_metadata(&dir).is_err() {
            continue;
        }
        if !canon(&dir).starts_with(&lib_real) {
            excluded.push(Excluded {
                path: dir.display().to_string(),
                reason: "la carpeta es un enlace que sale de ~/Library".to_string(),
            });
            continue;
        }
        let rd = match fs::read_dir(&dir) {
            Ok(rd) => rd,
            Err(e) => {
                excluded.push(Excluded {
                    path: dir.display().to_string(),
                    reason: format!("no se pudo leer ({e}); ¿falta el Acceso total al disco?"),
                });
                continue;
            }
        };
        for e in rd.flatten() {
            let lname = e.file_name().to_string_lossy().to_ascii_lowercase();
            if is_apple(&lname) {
                continue;
            }
            let Some(confidence) = (d.rule)(&lname, &m) else {
                continue;
            };
            let path = e.path();
            let escapes =
                e.file_type().is_ok_and(|t| t.is_symlink()) && !canon(&path).starts_with(&lib_real);
            if escapes {
                excluded.push(Excluded {
                    path: path.display().to_string(),
                    reason: "enlace simbólico que apunta fuera de ~/Library".to_string(),
                });
                continue;
            }
            if found.get(&path).is_some_and(|p| p.confidence <= confidence) {
                continue;
            }
            if m.vendor.as_deref() == Some(lname.as_str()) {
                // Dentro de la carpeta del proveedor, lo que lleva el nombre de la app
                // (`Google/AndroidStudio2024.1`) sí es probable de esa app.
                vendor_children(&path, &m, d.category, &lib_real, &mut found);
            }
            let cand = Leftover {
                size_bytes: size_of(&path),
                category: d.category.to_string(),
                confidence,
                preselected: confidence != Confidence::Compartido,
                path: path.display().to_string(),
            };
            found.insert(path, cand);
        }
    }
    let mut list: Vec<Leftover> = found.into_values().collect();
    list.sort_by(|a, b| {
        (a.confidence, &a.category, &a.path).cmp(&(b.confidence, &b.category, &b.path))
    });
    let preselected_bytes = list
        .iter()
        .filter(|l| l.preselected)
        .map(|l| l.size_bytes)
        .sum();
    Ok(LeftoversReport {
        app: AppSummary {
            bundle_id: app.bundle_id.clone(),
            name: app.name.clone(),
            path: app.path.display().to_string(),
            size_bytes: size_of(&app.path),
            running: is_running(&app.path)?,
        },
        leftovers: list,
        excluded,
        homebrew_cask: find_cask(loc, app),
        receipts: find_receipts(loc, app),
        preselected_bytes,
    })
}

/// Hijos de una carpeta de proveedor (`Google/…`). Nunca se preseleccionan: `probable` solo si el
/// nombre (sin espacios ni guiones, mínimo 4 letras, no genérico) es IGUAL al nombre completo de
/// la app; si solo empieza por él (`AndroidStudio2024.1`) es `compartido`. No sigue enlaces.
fn vendor_children(
    vendor_dir: &Path,
    m: &Matcher,
    category: &str,
    lib_real: &Path,
    found: &mut BTreeMap<PathBuf, Leftover>,
) {
    let squash = |s: &str| s.replace([' ', '-', '_'], "");
    let want: Vec<String> = m
        .names
        .iter()
        .map(|n| squash(n))
        .filter(|n| n.len() >= 4)
        .collect();
    let Ok(rd) = fs::read_dir(vendor_dir) else {
        return;
    };
    for e in rd.flatten() {
        let name = squash(&e.file_name().to_string_lossy().to_ascii_lowercase());
        let path = e.path();
        let is_link = e.file_type().is_ok_and(|t| t.is_symlink());
        if is_apple(&name)
            || !want.iter().any(|w| name.starts_with(w.as_str()))
            || (is_link && !canon(&path).starts_with(lib_real))
        {
            continue;
        }
        let confidence = if want
            .iter()
            .any(|w| &name == w && named(w) == Confidence::Probable)
        {
            Confidence::Probable
        } else {
            Confidence::Compartido
        };
        found.insert(
            path.clone(),
            Leftover {
                size_bytes: size_of(&path),
                category: category.to_string(),
                confidence,
                preselected: confidence != Confidence::Compartido,
                path: path.display().to_string(),
            },
        );
    }
}

/// Cask de Homebrew que instaló este `.app`: `Caskroom/<token>/<versión>/<Nombre>.app`.
fn find_cask(loc: &Locations, app: &AppInfo) -> Option<Cask> {
    let want = format!("{}.app", app.name).to_ascii_lowercase();
    for room in &loc.caskrooms {
        let Ok(rd) = fs::read_dir(room) else { continue };
        let mut tokens: Vec<_> = rd.flatten().collect();
        tokens.sort_by_key(|e| e.file_name());
        for t in tokens {
            let Ok(versions) = fs::read_dir(t.path()) else {
                continue;
            };
            for v in versions.flatten() {
                let Ok(entries) = fs::read_dir(v.path()) else {
                    continue;
                };
                if entries
                    .flatten()
                    .any(|e| e.file_name().to_string_lossy().to_ascii_lowercase() == want)
                {
                    let token = t.file_name().to_string_lossy().into_owned();
                    return Some(Cask {
                        uninstall_command: format!("brew uninstall --cask {token}"),
                        path: t.path().display().to_string(),
                        token,
                    });
                }
            }
        }
    }
    None
}

/// Recibos de instalador (`/var/db/receipts/<id>*.plist`), solo informativo.
fn find_receipts(loc: &Locations, app: &AppInfo) -> Vec<Receipt> {
    let id = app.bundle_id.to_ascii_lowercase();
    let Ok(rd) = fs::read_dir(&loc.receipts) else {
        return Vec::new();
    };
    let mut v: Vec<Receipt> = rd
        .flatten()
        .filter_map(|e| {
            let name = e.file_name().to_string_lossy().into_owned();
            let stem = name.strip_suffix(".plist")?.to_string();
            stem.to_ascii_lowercase().starts_with(&id).then(|| Receipt {
                id: stem,
                path: e.path().display().to_string(),
            })
        })
        .collect();
    v.sort_by(|a, b| a.id.cmp(&b.id));
    v
}
