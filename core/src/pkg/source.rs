//! Orígenes de paquetes (P-17, 12.4, 12.5): carpeta, `file://`, `https://`, `http://` solo a
//! loopback y `github:<dueño>/<repo>` por la API de releases. Todo lo que se baja pasa por
//! aquí; quien lo pide (`install`, `status`) verifica con `verify` antes de interpretarlo.
//!
//! El token de GitHub solo se lee de `CREWDECK_GITHUB_TOKEN` o de
//! `~/.config/crewdeck/github-token` (dueño el usuario, sin permisos de grupo ni otros), solo
//! se envía a la máquina de la API y las redirecciones se siguen a mano sin él. No se imprime
//! en ningún sitio: ni los errores ni `--json` lo llevan.

use super::manifest::VersionKey;
use super::util::{hex, iso8601, safe_name};
use super::Env;
use crate::config::Config;
use crate::contract::CoreSource;
use crate::error::Error;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::Duration;

/// Tope de los ficheros pequeños (`SHA256SUMS`, `index.json`, manifiestos, JSON de GitHub).
pub const SMALL_LIMIT: u64 = 8 * 1024 * 1024;
/// Tope del archivo de Mole (el manifiesto declara el tamaño real; esto es el techo).
pub const ARCHIVE_LIMIT: u64 = 1024 * 1024 * 1024;

const MAX_REDIRECTS: u32 = 5;
const DEFAULT_API: &str = "https://api.github.com";

fn unavailable(msg: impl Into<String>) -> Error {
    Error::CoreSourceUnavailable(msg.into())
}

// ---------------------------------------------------------------------------------------------
// URL (solo lo que hace falta: esquema, máquina y puerto)

struct Parts<'a> {
    scheme: &'a str,
    host: &'a str,
    port: Option<&'a str>,
}

fn split_url(u: &str) -> Option<Parts<'_>> {
    let (scheme, rest) = u.split_once("://")?;
    let authority = rest.split(['/', '?', '#']).next()?;
    // Sin credenciales en la URL ni caracteres raros en la máquina.
    if authority.is_empty()
        || !authority
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b':' | b'[' | b']'))
    {
        return None;
    }
    let (host, port) = if authority.starts_with('[') {
        let end = authority.find(']')?;
        let port = authority[end + 1..].strip_prefix(':');
        (&authority[..=end], port)
    } else {
        match authority.split_once(':') {
            Some((h, p)) => (h, Some(p)),
            None => (authority, None),
        }
    };
    let port_ok = port.is_none_or(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit()));
    (port_ok && !host.is_empty()).then_some(Parts { scheme, host, port })
}

fn is_loopback(host: &str) -> bool {
    host.eq_ignore_ascii_case("localhost") || host == "127.0.0.1" || host == "[::1]"
}

/// `https://` siempre; `http://` solo hacia `localhost`, `127.0.0.1` o `[::1]` (P-17).
pub fn check_url(u: &str) -> Result<(), Error> {
    let p = split_url(u).ok_or_else(|| unavailable(format!("URL no válida: {u}")))?;
    match p.scheme {
        "https" => Ok(()),
        "http" if is_loopback(p.host) => Ok(()),
        "http" => Err(unavailable(format!(
            "`http://` solo se acepta hacia localhost, 127.0.0.1 o [::1] (no {}): usa https",
            p.host
        ))),
        s => Err(unavailable(format!("esquema `{s}` no soportado"))),
    }
}

/// Misma máquina: esquema, nombre y puerto iguales.
fn same_machine(a: &str, b: &str) -> bool {
    match (split_url(a), split_url(b)) {
        (Some(a), Some(b)) => {
            a.scheme == b.scheme && a.host.eq_ignore_ascii_case(b.host) && a.port == b.port
        }
        _ => false,
    }
}

/// Destino de una redirección: absoluto o ruta absoluta en la misma máquina.
fn join_location(base: &str, loc: &str) -> Result<String, Error> {
    if loc.contains("://") {
        return Ok(loc.to_string());
    }
    if loc.starts_with('/') && !loc.starts_with("//") {
        let (scheme, rest) = base
            .split_once("://")
            .ok_or_else(|| unavailable("URL rota"))?;
        let authority = rest.split(['/', '?', '#']).next().unwrap_or(rest);
        return Ok(format!("{scheme}://{authority}{loc}"));
    }
    Err(unavailable(format!("redirección no soportada: {loc}")))
}

// ---------------------------------------------------------------------------------------------
// Qué origen: --from > core_source > por defecto (P-17)

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Kind {
    Folder(PathBuf),
    /// Base con `/` final.
    Url(String),
    Github {
        owner: String,
        repo: String,
    },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Source {
    pub kind: Kind,
    pub location: String,
    /// `flag`, `config` o `default`.
    pub from: &'static str,
}

impl Source {
    /// `github:tw93/Mole`: la release oficial, que `core update` parchea en el cliente.
    pub fn is_upstream(&self) -> bool {
        matches!(&self.kind, Kind::Github { owner, repo }
            if owner.eq_ignore_ascii_case("tw93") && repo.eq_ignore_ascii_case("Mole"))
    }

    pub fn parse(location: &str, from: &'static str) -> Result<Source, Error> {
        let kind = if let Some(rest) = location.strip_prefix("github:") {
            match rest.split_once('/') {
                Some((o, r)) if safe_name(o) && safe_name(r) => Kind::Github {
                    owner: o.to_string(),
                    repo: r.to_string(),
                },
                _ => {
                    return Err(unavailable(format!(
                        "origen github no válido: {location} (github:<dueño>/<repo>)"
                    )));
                }
            }
        } else if location.starts_with("https://") || location.starts_with("http://") {
            check_url(location)?;
            let mut base = location.to_string();
            if !base.ends_with('/') {
                base.push('/');
            }
            Kind::Url(base)
        } else if let Some(path) = location.strip_prefix("file://") {
            Kind::Folder(PathBuf::from(path))
        } else if location.contains("://") {
            return Err(unavailable(format!(
                "esquema no soportado en el origen: {location}"
            )));
        } else {
            Kind::Folder(PathBuf::from(location))
        };
        Ok(Source {
            kind,
            location: location.to_string(),
            from,
        })
    }

    /// Para `core_status.source` (el contrato llama `https` a cualquier URL).
    pub fn contract(&self) -> CoreSource {
        CoreSource {
            kind: match self.kind {
                Kind::Folder(_) => "folder",
                Kind::Url(_) => "https",
                Kind::Github { .. } => "github",
            }
            .to_string(),
            location: self.location.clone(),
            from: self.from.to_string(),
        }
    }
}

/// `Ok(None)` si no hay ningún origen configurado.
pub fn resolve(env: &Env, cfg: &Config, flag: Option<&str>) -> Result<Option<Source>, Error> {
    let pick = |s: Option<&str>| s.filter(|s| !s.is_empty()).map(str::to_string);
    if let Some(f) = flag {
        return Source::parse(f, "flag").map(Some);
    }
    if let Some(c) = pick(cfg.core_source.as_deref()) {
        return Source::parse(&c, "config").map(Some);
    }
    match pick(env.default_source.as_deref()) {
        Some(d) => Source::parse(&d, "default").map(Some),
        None => Ok(None),
    }
}

pub fn require(src: Option<Source>) -> Result<Source, Error> {
    src.ok_or_else(|| {
        unavailable("no hay origen de paquetes: usa --from, `core_source` en config.toml o un crewdeck con origen por defecto")
    })
}

// ---------------------------------------------------------------------------------------------
// Token de GitHub (12.5)

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TokenOrigin {
    Env,
    File(PathBuf),
}

pub fn token_path(env: &Env) -> Option<PathBuf> {
    env.home
        .as_ref()
        .map(|h| h.join(".config/crewdeck/github-token"))
}

/// Variable primero; si no, el fichero (que se rechaza con permisos abiertos o de otro dueño).
/// Devuelve el valor y de dónde sale; el valor nunca debe imprimirse.
pub fn load_token(env: &Env) -> Result<Option<(String, TokenOrigin)>, Error> {
    if let Some(t) = env
        .token_env
        .as_deref()
        .map(str::trim)
        .filter(|t| !t.is_empty())
    {
        return Ok(Some((t.to_string(), TokenOrigin::Env)));
    }
    let Some(path) = token_path(env) else {
        return Ok(None);
    };
    let meta = match std::fs::metadata(&path) {
        Ok(m) => m,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(e) => {
            return Err(Error::CoreCredentialsInvalid(format!(
                "no se puede leer {}: {e}",
                path.display()
            )));
        }
    };
    let bad = |why: &str| {
        Error::CoreCredentialsInvalid(format!(
            "{} {why}: corrígelo (chmod 600) y no se usará hasta entonces",
            path.display()
        ))
    };
    if !meta.is_file() {
        return Err(bad("no es un fichero normal"));
    }
    if meta.uid() != env.euid {
        return Err(bad("no es de tu usuario"));
    }
    if meta.mode() & 0o077 != 0 {
        return Err(bad("tiene permisos para grupo u otros"));
    }
    let text =
        std::fs::read_to_string(&path).map_err(|e| bad(&format!("no se pudo leer ({e})")))?;
    let line = text.lines().map(str::trim).find(|l| !l.is_empty());
    match line {
        Some(l)
            if !l
                .bytes()
                .any(|b| b.is_ascii_whitespace() || b.is_ascii_control()) =>
        {
            Ok(Some((l.to_string(), TokenOrigin::File(path))))
        }
        _ => Err(bad("no contiene un token de una línea")),
    }
}

// ---------------------------------------------------------------------------------------------
// Abrir el origen

#[derive(Deserialize)]
struct GhAsset {
    id: u64,
    name: String,
}

#[derive(Deserialize)]
struct GhRelease {
    tag_name: String,
    #[serde(default)]
    draft: bool,
    #[serde(default)]
    prerelease: bool,
    #[serde(default)]
    assets: Vec<GhAsset>,
}

struct Release {
    version: String,
    /// Tag de la release (en `github:` de Crewdeck, `core-<os>-<ver>`; en la oficial, `V1.75.0`).
    tag: String,
    assets: BTreeMap<String, u64>,
}

/// Nombre con el que `Origin::download` pide el zip del código fuente de la release oficial
/// (`GET <api>/repos/<dueño>/<repo>/zipball/<tag>`).
pub const ZIPBALL: &str = "source.zip";

/// La release oficial de Mole, de donde `core update` baja el código y los binarios (U1).
pub const UPSTREAM: &str = "github:tw93/Mole";

enum Backend {
    Folder(PathBuf),
    Url(String),
    Github {
        api: String,
        owner: String,
        repo: String,
        release: Release,
    },
}

pub struct Origin {
    backend: Backend,
    agent: ureq::Agent,
    token: Option<String>,
}

fn agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .redirects(0)
        .timeout_connect(Duration::from_secs(15))
        .timeout_read(Duration::from_secs(60))
        .user_agent(concat!("crewdeck/", env!("CARGO_PKG_VERSION")))
        .build()
}

/// El tipo de un fallo de lectura al pasar de `ureq`/`io` a un error del contrato.
fn rate_limit(resp: &ureq::Response) -> Option<String> {
    let remaining = resp.header("x-ratelimit-remaining")?;
    if remaining.trim() != "0" {
        return None;
    }
    let reset = resp
        .header("x-ratelimit-reset")
        .and_then(|v| v.trim().parse::<i64>().ok())?;
    Some(format!(
        "límite de peticiones de la API alcanzado; se restablece a las {} (UTC)",
        iso8601(reset)
    ))
}

fn status_error(code: u16, resp: &ureq::Response) -> Error {
    if matches!(code, 403 | 429) {
        if let Some(m) = rate_limit(resp) {
            return unavailable(m);
        }
    }
    unavailable(match code {
        401 => "el origen rechazó las credenciales (401)".to_string(),
        403 => "el origen negó el acceso (403)".to_string(),
        c => format!("el origen respondió {c}"),
    })
}

impl Origin {
    /// `version` solo cuenta en `github:` (elige la release `core-<os>-<version>`); en carpeta y
    /// URL la versión la fija el contenido del origen.
    pub fn open(env: &Env, src: &Source, version: Option<&str>) -> Result<Origin, Error> {
        let agent = agent();
        match &src.kind {
            Kind::Folder(dir) => {
                if !dir.is_dir() {
                    return Err(unavailable(format!("{} no es una carpeta", dir.display())));
                }
                Ok(Origin {
                    backend: Backend::Folder(dir.clone()),
                    agent,
                    token: None,
                })
            }
            Kind::Url(base) => Ok(Origin {
                backend: Backend::Url(base.clone()),
                agent,
                token: None,
            }),
            Kind::Github { owner, repo } => {
                let api = env
                    .github_api
                    .as_deref()
                    .filter(|a| !a.is_empty())
                    .unwrap_or(DEFAULT_API)
                    .trim_end_matches('/')
                    .to_string();
                check_url(&api)?;
                // Antes de cualquier petición: con permisos abiertos no se envía nada.
                let token = load_token(env)?.map(|(t, _)| t);
                let mut o = Origin {
                    backend: Backend::Url(String::new()),
                    agent,
                    token,
                };
                let release = o.select_release(env, &api, owner, repo, version)?;
                o.backend = Backend::Github {
                    api,
                    owner: owner.clone(),
                    repo: repo.clone(),
                    release,
                };
                Ok(o)
            }
        }
    }

    fn list_releases(&self, api: &str, owner: &str, repo: &str) -> Result<Vec<GhRelease>, Error> {
        let url = format!("{api}/repos/{owner}/{repo}/releases?per_page=30");
        let resp = self
            .http_get(&url, Some("application/vnd.github+json"), Some(api))?
            .ok_or_else(|| {
                unavailable(format!(
                    "github:{owner}/{repo} no existe (o es privado y falta el token)"
                ))
            })?;
        let body = read_all(resp.into_reader(), SMALL_LIMIT)?;
        serde_json::from_slice(&body).map_err(|e| {
            unavailable(format!(
                "la respuesta de la API de releases no es la esperada: {e}"
            ))
        })
    }

    /// Abre la release oficial de Mole más reciente (o la de `tag`): estable, no borrador y con
    /// tag `V<x>.<y>.<z>` (el repo tiene también tags `-linux` y `-windows`). Una sola petición.
    pub fn open_upstream(env: &Env, src: &Source, tag: Option<&str>) -> Result<Origin, Error> {
        let Kind::Github { owner, repo } = &src.kind else {
            return Err(Error::Internal("origen oficial sin github".to_string()));
        };
        let api = env
            .github_api
            .as_deref()
            .filter(|a| !a.is_empty())
            .unwrap_or(DEFAULT_API)
            .trim_end_matches('/')
            .to_string();
        check_url(&api)?;
        let token = load_token(env)?.map(|(t, _)| t);
        let mut o = Origin {
            backend: Backend::Url(String::new()),
            agent: agent(),
            token,
        };
        let best = o
            .list_releases(&api, owner, repo)?
            .into_iter()
            .filter(|r| !r.draft && !r.prerelease)
            .filter_map(|r| {
                let v = upstream_version(&r.tag_name)?;
                Some((v, r))
            })
            .filter(|(_, r)| tag.is_none_or(|t| t == r.tag_name))
            .max_by(|(a, _), (b, _)| semver_cmp(a, b));
        let Some((_, r)) = best else {
            return Err(Error::CorePackageNotFound(match tag {
                Some(t) => format!("github:{owner}/{repo} no tiene la release {t}"),
                None => format!("github:{owner}/{repo} no tiene ninguna release V<x>.<y>.<z>"),
            }));
        };
        o.backend = Backend::Github {
            api,
            owner: owner.clone(),
            repo: repo.clone(),
            release: Release {
                version: r.tag_name.clone(),
                tag: r.tag_name,
                assets: r.assets.into_iter().map(|a| (a.name, a.id)).collect(),
            },
        };
        Ok(o)
    }

    /// Tag de la release elegida en `github:` (`V1.75.0` en la oficial).
    pub fn release_tag(&self) -> Option<&str> {
        match &self.backend {
            Backend::Github { release, .. } => Some(&release.tag),
            _ => None,
        }
    }

    pub fn has_asset(&self, name: &str) -> bool {
        match &self.backend {
            Backend::Github { release, .. } => release.assets.contains_key(name),
            _ => false,
        }
    }

    fn select_release(
        &self,
        env: &Env,
        api: &str,
        owner: &str,
        repo: &str,
        version: Option<&str>,
    ) -> Result<Release, Error> {
        let releases = self.list_releases(api, owner, repo)?;
        let prefix = format!("core-{}-", env.platform.os);
        let best = releases
            .into_iter()
            .filter(|r| !r.draft)
            .filter_map(|r| {
                let v = r.tag_name.strip_prefix(&prefix)?.to_string();
                safe_name(&v).then_some((v, r))
            })
            .filter(|(v, _)| version.is_none_or(|want| want == v))
            .max_by(|(a, _), (b, _)| {
                VersionKey::from_version(a)
                    .cmp(&VersionKey::from_version(b))
                    .then_with(|| a.cmp(b))
            });
        match best {
            Some((version, r)) => Ok(Release {
                version,
                tag: r.tag_name,
                assets: r.assets.into_iter().map(|a| (a.name, a.id)).collect(),
            }),
            None => Err(Error::CorePackageNotFound(match version {
                Some(v) => format!("github:{owner}/{repo} no tiene la release {prefix}{v}"),
                None => format!("github:{owner}/{repo} no tiene ninguna release {prefix}*"),
            })),
        }
    }

    /// Versión que ya dice el origen sin abrir nada más (la del tag en `github:`).
    pub fn version_hint(&self) -> Option<&str> {
        match &self.backend {
            Backend::Github { release, .. } => Some(&release.version),
            _ => None,
        }
    }

    /// Nombres de piezas con este sufijo (solo `github:`, que los conoce sin otra petición).
    pub fn asset_ending(&self, suffix: &str) -> Option<String> {
        match &self.backend {
            Backend::Github { release, .. } => {
                release.assets.keys().find(|n| n.ends_with(suffix)).cloned()
            }
            _ => None,
        }
    }

    /// GET con las redirecciones a mano. `api` es la máquina a la que se puede enviar el token.
    fn http_get(
        &self,
        first: &str,
        accept: Option<&str>,
        api: Option<&str>,
    ) -> Result<Option<ureq::Response>, Error> {
        let mut url = first.to_string();
        for _ in 0..=MAX_REDIRECTS {
            check_url(&url)?;
            let mut req = self.agent.get(&url);
            if let Some(a) = accept {
                req = req.set("Accept", a);
            }
            if let (Some(token), Some(api)) = (&self.token, api) {
                if same_machine(&url, api) {
                    req = req.set("Authorization", &format!("Bearer {token}"));
                }
            }
            match req.call() {
                Ok(resp) if (300..400).contains(&resp.status()) => {
                    let loc = resp
                        .header("Location")
                        .ok_or_else(|| unavailable("redirección sin Location"))?;
                    url = join_location(&url, loc)?;
                }
                Ok(resp) => return Ok(Some(resp)),
                Err(ureq::Error::Status(404, _)) => return Ok(None),
                Err(ureq::Error::Status(code, resp)) => return Err(status_error(code, &resp)),
                Err(ureq::Error::Transport(t)) => {
                    return Err(unavailable(format!("no se pudo leer {url}: {t}")));
                }
            }
        }
        Err(unavailable("demasiadas redirecciones"))
    }

    /// Lector del cuerpo de `name`; `Ok(None)` si el origen no lo tiene.
    fn open_reader(&self, name: &str) -> Result<Option<Box<dyn Read + Send>>, Error> {
        if !safe_name(name) {
            return Err(Error::Internal(format!(
                "nombre de pieza no válido: {name}"
            )));
        }
        match &self.backend {
            Backend::Folder(dir) => match std::fs::File::open(dir.join(name)) {
                Ok(f) => Ok(Some(Box::new(f))),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
                Err(e) => Err(unavailable(format!("{}: {e}", dir.join(name).display()))),
            },
            Backend::Url(base) => Ok(self
                .http_get(&format!("{base}{name}"), None, None)?
                .map(|r| Box::new(r.into_reader()) as Box<dyn Read + Send>)),
            Backend::Github {
                api,
                owner,
                repo,
                release,
            } => {
                if name == ZIPBALL {
                    // El código fuente de la release; redirige a codeload sin token.
                    let url = format!("{api}/repos/{owner}/{repo}/zipball/{}", release.tag);
                    return Ok(self
                        .http_get(&url, None, Some(api))?
                        .map(|r| Box::new(r.into_reader()) as Box<dyn Read + Send>));
                }
                let Some(id) = release.assets.get(name) else {
                    return Ok(None);
                };
                let url = format!("{api}/repos/{owner}/{repo}/releases/assets/{id}");
                Ok(self
                    .http_get(&url, Some("application/octet-stream"), Some(api))?
                    .map(|r| Box::new(r.into_reader()) as Box<dyn Read + Send>))
            }
        }
    }

    pub fn get_optional(&self, name: &str, limit: u64) -> Result<Option<Vec<u8>>, Error> {
        match self.open_reader(name)? {
            Some(r) => read_all(r, limit).map(Some),
            None => Ok(None),
        }
    }

    pub fn get(&self, name: &str, limit: u64) -> Result<Vec<u8>, Error> {
        self.get_optional(name, limit)?
            .ok_or_else(|| unavailable(format!("el origen no tiene {name}")))
    }

    /// Baja `name` a `dest` (que no debe existir) y devuelve su SHA256 y su tamaño.
    pub fn download(&self, name: &str, dest: &Path, limit: u64) -> Result<(String, u64), Error> {
        let mut r = self
            .open_reader(name)?
            .ok_or_else(|| unavailable(format!("el origen no tiene {name}")))?;
        let mut out = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(dest)
            .map_err(|e| Error::Internal(format!("{}: {e}", dest.display())))?;
        let mut h = Sha256::new();
        let mut buf = [0u8; 64 * 1024];
        let mut total = 0u64;
        loop {
            let n = r
                .read(&mut buf)
                .map_err(|e| unavailable(format!("se cortó la descarga de {name}: {e}")))?;
            if n == 0 {
                break;
            }
            total += n as u64;
            if total > limit {
                return Err(Error::CoreIntegrityFailed(format!(
                    "{name} supera los {limit} bytes declarados"
                )));
            }
            h.update(&buf[..n]);
            out.write_all(&buf[..n])
                .map_err(|e| Error::Internal(format!("{}: {e}", dest.display())))?;
        }
        out.sync_all()
            .map_err(|e| Error::Internal(format!("{}: {e}", dest.display())))?;
        Ok((hex(h.finalize().as_slice()), total))
    }
}

fn read_all(r: impl Read, limit: u64) -> Result<Vec<u8>, Error> {
    let mut buf = Vec::new();
    r.take(limit + 1)
        .read_to_end(&mut buf)
        .map_err(|e| unavailable(format!("se cortó la lectura: {e}")))?;
    if buf.len() as u64 > limit {
        return Err(Error::CoreIntegrityFailed(format!(
            "una pieza supera el tope de {limit} bytes"
        )));
    }
    Ok(buf)
}

/// `V1.75.0` → `1.75.0`; cualquier otro tag (`V0.8.0-linux`, `V1.2.3-windows`, `nightly`) → `None`.
pub fn upstream_version(tag: &str) -> Option<String> {
    let v = tag.strip_prefix('V')?;
    let parts: Vec<&str> = v.split('.').collect();
    (parts.len() == 3
        && parts
            .iter()
            .all(|p| !p.is_empty() && p.len() <= 6 && p.bytes().all(|b| b.is_ascii_digit())))
    .then(|| v.to_string())
}

fn semver_cmp(a: &str, b: &str) -> std::cmp::Ordering {
    let n = |s: &str| -> Vec<u64> { s.split('.').map(|p| p.parse().unwrap_or(0)).collect() };
    n(a).cmp(&n(b))
}
