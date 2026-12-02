//! Clasificador de ficheros (`kind` del contrato, 6.6 del plan).
//!
//! Orden de resolución: nombre exacto → regla de ruta con `first` → extensión compuesta más
//! larga → extensión simple (sin distinguir mayúsculas) → regla de ruta → firma de los primeros
//! bytes → `other`. Las reglas de ruta (`[paths]`) solo se aplican si el llamador da la ruta
//! completa (`classify_path`, `coverage`).
//! Los datos son `core/data/filetypes.toml` (generado por `tools/gen_filetypes/`) más
//! `core/data/filetypes.overrides.toml` (a mano; gana siempre), ambos compilados dentro del binario.

use crate::contract::Kind;
use crate::error::Error;
use serde::Deserialize;
use std::collections::{BTreeMap, HashMap};
use std::fs::{self, File};
use std::io::Read;
use std::path::{Component, Path, PathBuf};
use std::sync::OnceLock;

pub const BUILTIN_DATA: &str = include_str!("../data/filetypes.toml");
pub const BUILTIN_OVERRIDES: &str = include_str!("../data/filetypes.overrides.toml");

/// Versión del formato de los ficheros de datos.
pub const DATA_SCHEMA_VERSION: u32 = 1;

/// Bytes que lee `coverage` de cada fichero para la firma (MPEG-TS necesita 189).
const HEAD_LEN: usize = 512;
/// Componentes máximos de una extensión compuesta (`tar.gz` = 2).
const MAX_COMPOUND_PARTS: usize = 3;

const OTHER: &str = "other";

/// Forma de los dos ficheros de datos.
#[derive(Debug, Default, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DataFile {
    pub schema_version: u32,
    #[serde(default)]
    pub categories: HashMap<String, CategoryDef>,
    /// Clave en minúsculas, sin punto.
    #[serde(default)]
    pub extensions: HashMap<String, String>,
    #[serde(default)]
    pub compound: HashMap<String, String>,
    /// Nombre de fichero exacto (distingue mayúsculas).
    #[serde(default)]
    pub names: HashMap<String, String>,
    /// Patrón de ruta (ver [`glob_matches`]) → categoría. Para ficheros sin tipo por nombre.
    #[serde(default)]
    pub paths: HashMap<String, PathRule>,
    /// Patrón de ruta → motivo: lo que `coverage` excluye por defecto (y lo dice en la salida).
    #[serde(default)]
    pub coverage_exclude: HashMap<String, String>,
}

/// Regla de `[paths]`: `"cat"` solo clasifica lo que nombre y extensión no clasifican;
/// `{ category = "cat", first = true }` gana también a la extensión (no al nombre exacto).
#[derive(Debug, Clone, Deserialize)]
#[serde(untagged)]
pub enum PathRule {
    Category(String),
    Detailed(PathRuleDetail),
}

#[derive(Debug, Clone, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PathRuleDetail {
    pub category: String,
    #[serde(default)]
    pub first: bool,
}

impl PathRule {
    pub fn category(&self) -> &str {
        match self {
            PathRule::Category(c) => c,
            PathRule::Detailed(d) => &d.category,
        }
    }

    pub fn first(&self) -> bool {
        matches!(self, PathRule::Detailed(d) if d.first)
    }
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CategoryDef {
    pub label: String,
}

pub fn parse_data(text: &str) -> Result<DataFile, Error> {
    let data: DataFile = toml::from_str(text)
        .map_err(|e| Error::Internal(format!("datos de tipos de fichero inválidos: {e}")))?;
    if data.schema_version != DATA_SCHEMA_VERSION {
        return Err(Error::Internal(format!(
            "datos de tipos de fichero con schema_version {} (se esperaba {DATA_SCHEMA_VERSION})",
            data.schema_version
        )));
    }
    Ok(data)
}

/// Patrón de ruta de `[paths]`, `[coverage_exclude]` y `--exclude`. Gramática, anclada a
/// componentes (nunca a trozos de nombre):
/// - empieza por `~/` (bajo el home), `/` (ruta absoluta) o `**/` (en cualquier sitio);
/// - `**` solo, como componente entero: cero o más componentes; al final exige al menos uno;
/// - `*` dentro de un componente: cualquier texto sin `/`; el resto es literal y distingue
///   mayúsculas.
#[derive(Debug, Clone)]
struct PathPattern {
    anchor: Anchor,
    segs: Vec<Seg>,
    /// Componentes sin comodín: a más literales, más específica.
    literals: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Anchor {
    Home,
    Root,
    Any,
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum Seg {
    Deep,
    Name(String),
}

impl PathPattern {
    fn parse(pattern: &str) -> Result<PathPattern, String> {
        let (anchor, rest) = if let Some(r) = pattern.strip_prefix("~/") {
            (Anchor::Home, r)
        } else if let Some(r) = pattern.strip_prefix('/') {
            (Anchor::Root, r)
        } else if pattern.starts_with("**/") {
            (Anchor::Any, pattern)
        } else {
            return Err("debe empezar por `~/`, `/` o `**/`".to_string());
        };
        let mut segs: Vec<Seg> = Vec::new();
        for part in rest.split('/') {
            let seg = match part {
                "" => return Err("componente vacío".to_string()),
                "**" => Seg::Deep,
                p if p.contains("**") => {
                    return Err(format!("`**` debe ser un componente entero: {p:?}"))
                }
                p => Seg::Name(p.to_string()),
            };
            if seg == Seg::Deep && segs.last() == Some(&Seg::Deep) {
                return Err("`**` seguidos".to_string());
            }
            segs.push(seg);
        }
        let literals = segs
            .iter()
            .filter(|s| matches!(s, Seg::Name(n) if !n.contains('*')))
            .count();
        Ok(PathPattern {
            anchor,
            segs,
            literals,
        })
    }

    fn is_match(&self, parts: &PathParts) -> bool {
        let comps: &[String] = match self.anchor {
            Anchor::Any => &parts.comps,
            Anchor::Root if parts.absolute => &parts.comps,
            Anchor::Home => match &parts.under_home {
                Some(c) => c,
                None => return false,
            },
            Anchor::Root => return false,
        };
        match_segs(&self.segs, comps)
    }
}

fn match_segs(segs: &[Seg], comps: &[String]) -> bool {
    match segs.split_first() {
        None => comps.is_empty(),
        Some((Seg::Deep, [])) => !comps.is_empty(),
        Some((Seg::Deep, rest)) => (0..=comps.len()).any(|n| match_segs(rest, &comps[n..])),
        Some((Seg::Name(p), rest)) => {
            comps.first().is_some_and(|c| name_matches(p, c)) && match_segs(rest, &comps[1..])
        }
    }
}

/// `*` casa cualquier texto (también vacío); lo demás, literal.
fn name_matches(pattern: &str, name: &str) -> bool {
    let parts: Vec<&str> = pattern.split('*').collect();
    if parts.len() == 1 {
        return pattern == name;
    }
    let (first, last) = (parts[0], parts[parts.len() - 1]);
    let Some(mut rest) = name.strip_prefix(first) else {
        return false;
    };
    for mid in &parts[1..parts.len() - 1] {
        match rest.find(mid) {
            Some(i) => rest = &rest[i + mid.len()..],
            None => return false,
        }
    }
    rest.ends_with(last)
}

/// Componentes de una ruta, calculados una vez por fichero.
struct PathParts {
    absolute: bool,
    comps: Vec<String>,
    under_home: Option<Vec<String>>,
}

impl PathParts {
    fn new(path: &Path, home: Option<&Path>) -> PathParts {
        PathParts {
            absolute: path.is_absolute(),
            comps: components(path),
            under_home: home
                .filter(|h| h.is_absolute())
                .and_then(|h| path.strip_prefix(h).ok())
                .map(components),
        }
    }
}

fn components(path: &Path) -> Vec<String> {
    path.components()
        .filter_map(|c| match c {
            Component::Normal(n) => Some(n.to_string_lossy().into_owned()),
            _ => None,
        })
        .collect()
}

/// ¿Casa `path` con `pattern`? `home` resuelve el `~/` inicial (sin home, `~/` no casa nunca).
/// Error si el patrón no cumple la gramática.
pub fn glob_matches(pattern: &str, path: &Path, home: Option<&Path>) -> Result<bool, Error> {
    let p = PathPattern::parse(pattern)
        .map_err(|e| Error::Usage(format!("patrón de ruta {pattern:?} inválido: {e}")))?;
    Ok(p.is_match(&PathParts::new(path, home)))
}

#[derive(Debug)]
struct CompiledPathRule {
    pattern: PathPattern,
    category: String,
    first: bool,
    /// 1 = correcciones (ganan), 0 = generado.
    rank: u8,
}

/// Regla de exclusión de `coverage`: qué rutas no cuentan y por qué.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExcludeRule {
    pub pattern: String,
    pub reason: String,
}

/// Datos ya fusionados: las overrides sustituyen a lo generado, clave a clave.
#[derive(Debug, Default)]
pub struct Catalog {
    labels: HashMap<String, String>,
    extensions: HashMap<String, String>,
    compound: HashMap<String, String>,
    names: HashMap<String, String>,
    /// Ordenadas: la primera que casa es la ganadora.
    paths: Vec<CompiledPathRule>,
    default_excludes: Vec<ExcludeRule>,
}

impl Catalog {
    pub fn from_toml(base: &str, overrides: &str) -> Result<Catalog, Error> {
        let mut c = Catalog::default();
        let mut paths: BTreeMap<String, (PathRule, u8)> = BTreeMap::new();
        let mut excludes: BTreeMap<String, String> = BTreeMap::new();
        for (rank, text) in [(0u8, base), (1u8, overrides)] {
            let d = parse_data(text)?;
            c.labels
                .extend(d.categories.into_iter().map(|(id, def)| (id, def.label)));
            c.extensions.extend(d.extensions);
            c.compound.extend(d.compound);
            c.names.extend(d.names);
            paths.extend(d.paths.into_iter().map(|(k, r)| (k, (r, rank))));
            excludes.extend(d.coverage_exclude);
        }
        for (pattern, (rule, rank)) in paths {
            let compiled = PathPattern::parse(&pattern).map_err(|e| {
                Error::Internal(format!("datos de tipos: patrón {pattern:?} inválido: {e}"))
            })?;
            c.paths.push(CompiledPathRule {
                pattern: compiled,
                category: rule.category().to_string(),
                first: rule.first(),
                rank,
            });
        }
        // Correcciones antes que lo generado; después, la más específica (más literales, más
        // componentes). El orden de entrada (por patrón) desempata: el sort es estable.
        c.paths.sort_by(|a, b| {
            b.rank
                .cmp(&a.rank)
                .then_with(|| b.pattern.literals.cmp(&a.pattern.literals))
                .then_with(|| b.pattern.segs.len().cmp(&a.pattern.segs.len()))
        });
        for (pattern, reason) in excludes {
            PathPattern::parse(&pattern).map_err(|e| {
                Error::Internal(format!(
                    "datos de tipos: exclusión {pattern:?} inválida: {e}"
                ))
            })?;
            c.default_excludes.push(ExcludeRule { pattern, reason });
        }
        Ok(c)
    }

    /// Catálogo embebido en el binario.
    pub fn builtin() -> &'static Catalog {
        static BUILTIN: OnceLock<Catalog> = OnceLock::new();
        BUILTIN.get_or_init(|| {
            Catalog::from_toml(BUILTIN_DATA, BUILTIN_OVERRIDES)
                .expect("core/data/filetypes*.toml se valida en los tests")
        })
    }

    /// Exclusiones por defecto de `coverage` (`[coverage_exclude]`).
    pub fn default_excludes(&self) -> &[ExcludeRule] {
        &self.default_excludes
    }

    fn kind(&self, category: &str, extension: Option<&str>) -> Kind {
        Kind {
            category: category.to_string(),
            label: self.labels.get(category).cloned(),
            extension: extension.map(str::to_string),
        }
    }

    /// Solo por nombre (sin reglas de ruta): para quien no tiene la ruta completa.
    pub fn classify(&self, name: &str, is_dir: bool, head: Option<&[u8]>) -> Kind {
        self.classify_parts(name, None, is_dir, head)
    }

    /// Como [`Catalog::classify`], pero con la ruta completa: aplica también `[paths]`.
    /// `home` resuelve el `~/` de los patrones.
    pub fn classify_path(
        &self,
        path: &Path,
        home: Option<&Path>,
        is_dir: bool,
        head: Option<&[u8]>,
    ) -> Kind {
        let name = file_name(path);
        let parts = (!is_dir && !self.paths.is_empty()).then(|| PathParts::new(path, home));
        self.classify_parts(&name, parts.as_ref(), is_dir, head)
    }

    fn path_rule(&self, parts: &PathParts) -> Option<&CompiledPathRule> {
        self.paths.iter().find(|r| r.pattern.is_match(parts))
    }

    fn classify_parts(
        &self,
        name: &str,
        parts: Option<&PathParts>,
        is_dir: bool,
        head: Option<&[u8]>,
    ) -> Kind {
        if is_dir {
            return if name.len() > 4 && name.to_lowercase().ends_with(".app") {
                self.kind("app", Some("app"))
            } else {
                self.kind(OTHER, None)
            };
        }
        if let Some(cat) = self.names.get(name) {
            return self.kind(cat, None);
        }
        let lower = name.to_lowercase();
        // El punto inicial (`.gitignore`) no abre una extensión.
        let body = lower.strip_prefix('.').unwrap_or(&lower);
        let starts: Vec<usize> = body.match_indices('.').map(|(i, _)| i + 1).collect();
        let ext = starts.last().map(|&s| &body[s..]).filter(|e| !e.is_empty());
        let rule = parts.and_then(|p| self.path_rule(p));
        if let Some(r) = rule.filter(|r| r.first) {
            return self.kind(&r.category, ext);
        }
        // Compuesta: la más larga primero.
        for &s in &starts {
            let suffix = &body[s..];
            let n = suffix.matches('.').count() + 1;
            if (2..=MAX_COMPOUND_PARTS).contains(&n) {
                if let Some(cat) = self.compound.get(suffix) {
                    return self.kind(cat, Some(suffix));
                }
            }
        }
        if let Some(ext) = ext {
            if let Some(cat) = self.extensions.get(ext) {
                if ext == "ts" && head.is_some_and(is_mpeg_ts) {
                    return self.kind("video", Some(ext));
                }
                return self.kind(cat, Some(ext));
            }
        }
        // Sin tipo por nombre: la ruta, y después la firma de los primeros bytes.
        if let Some(r) = rule {
            return self.kind(&r.category, ext);
        }
        if let Some(cat) = head.and_then(signature) {
            return self.kind(cat, ext);
        }
        self.kind(OTHER, ext)
    }

    /// Recorre la ruta (sin seguir enlaces simbólicos) y suma los bytes de los ficheros
    /// regulares según queden clasificados o no. Lo que hay dentro de un `.app` cuenta como
    /// clasificado y lo ilegible se salta. Los ficheros que casan con una exclusión no entran
    /// en el total: se suman aparte, por regla. Las rutas se hacen absolutas antes de casar.
    pub fn coverage_with(&self, root: &Path, opts: &CoverageOptions) -> Result<Coverage, Error> {
        let meta = fs::symlink_metadata(root)
            .map_err(|e| Error::Usage(format!("no se puede leer {}: {e}", root.display())))?;
        let abs = std::path::absolute(root)
            .map_err(|e| Error::Usage(format!("no se puede leer {}: {e}", root.display())))?;
        let patterns: Vec<PathPattern> = opts
            .exclude
            .iter()
            .map(|r| {
                PathPattern::parse(&r.pattern)
                    .map_err(|e| Error::Usage(format!("exclusión {:?} inválida: {e}", r.pattern)))
            })
            .collect::<Result<_, _>>()?;
        let home = opts.home.as_deref();
        let mut excluded = vec![(0u64, 0u64); patterns.len()];
        let mut total = 0u64;
        let mut classified = 0u64;
        let mut by_ext: HashMap<String, u64> = HashMap::new();
        let mut stack = vec![(abs, meta, false)];
        while let Some((path, meta, in_app)) = stack.pop() {
            let name = file_name(&path);
            if meta.is_dir() {
                let in_app = in_app || self.classify(&name, true, None).category == "app";
                let Ok(rd) = fs::read_dir(&path) else {
                    continue;
                };
                for entry in rd.flatten() {
                    if let Ok(m) = fs::symlink_metadata(entry.path()) {
                        stack.push((entry.path(), m, in_app));
                    }
                }
            } else if meta.is_file() {
                let size = meta.len();
                let parts = PathParts::new(&path, home);
                if let Some(i) = patterns.iter().position(|p| p.is_match(&parts)) {
                    excluded[i].0 += size;
                    excluded[i].1 += 1;
                    continue;
                }
                total += size;
                let mut kind = self.classify_parts(&name, Some(&parts), false, None);
                if kind.category == OTHER && !in_app {
                    let head = read_head(&path);
                    kind = self.classify_parts(&name, Some(&parts), false, head.as_deref());
                }
                if in_app || kind.category != OTHER {
                    classified += size;
                } else {
                    let key = kind
                        .extension
                        .unwrap_or_else(|| "(sin extensión)".to_string());
                    *by_ext.entry(key).or_insert(0) += size;
                }
            }
        }
        let mut unclassified: Vec<(String, u64)> = by_ext.into_iter().collect();
        unclassified.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        let mut excluded: Vec<Excluded> = opts
            .exclude
            .iter()
            .zip(excluded)
            .filter(|(_, (_, files))| *files > 0)
            .map(|(r, (bytes, files))| Excluded {
                pattern: r.pattern.clone(),
                reason: r.reason.clone(),
                bytes,
                files,
            })
            .collect();
        excluded.sort_by(|a, b| {
            b.bytes
                .cmp(&a.bytes)
                .then_with(|| a.pattern.cmp(&b.pattern))
        });
        Ok(Coverage {
            total_bytes: total,
            classified_bytes: classified,
            unclassified,
            excluded,
        })
    }
}

fn file_name(path: &Path) -> String {
    path.file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default()
}

fn env_home() -> Option<PathBuf> {
    std::env::var_os("HOME")
        .filter(|h| !h.is_empty())
        .map(PathBuf::from)
}

/// Atajo con el catálogo embebido (la firma que usa el CLI).
pub fn classify(name: &str, is_dir: bool, head: Option<&[u8]>) -> Kind {
    Catalog::builtin().classify(name, is_dir, head)
}

/// Atajo con el catálogo embebido y `$HOME` para el `~/` de las reglas de ruta.
pub fn classify_path(path: &Path, is_dir: bool, head: Option<&[u8]>) -> Kind {
    Catalog::builtin().classify_path(path, env_home().as_deref(), is_dir, head)
}

/// Paquetes MPEG-TS: byte de sincronía 0x47 cada 188 bytes.
fn is_mpeg_ts(head: &[u8]) -> bool {
    head.len() > 188
        && head[0] == 0x47
        && head[188] == 0x47
        && head.get(376).is_none_or(|b| *b == 0x47)
}

fn signature(head: &[u8]) -> Option<&'static str> {
    const MACHO: [[u8; 4]; 4] = [
        [0xfe, 0xed, 0xfa, 0xce],
        [0xfe, 0xed, 0xfa, 0xcf],
        [0xce, 0xfa, 0xed, 0xfe],
        [0xcf, 0xfa, 0xed, 0xfe],
    ];
    let magic: [u8; 4] = head.get(..4)?.try_into().ok()?;
    if magic == [0xca, 0xfe, 0xba, 0xbe] {
        // Mach-O universal y clase de Java comparten magia: tras ella, la universal trae
        // el nº de arquitecturas (pocas) y Java la versión del formato (>= 45).
        let n = u32::from_be_bytes(head.get(4..8)?.try_into().ok()?);
        return (1..=30).contains(&n).then_some("executable");
    }
    if MACHO.contains(&magic) || magic == [0x7f, b'E', b'L', b'F'] {
        return Some("executable");
    }
    if head.starts_with(b"%PDF") {
        return Some("document");
    }
    if head.starts_with(b"SQLite format 3\0") {
        return Some("database");
    }
    if head.starts_with(b"#!") {
        return Some("code");
    }
    None
}

/// Lo que excluyó una regla de [`CoverageOptions`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Excluded {
    pub pattern: String,
    pub reason: String,
    pub bytes: u64,
    pub files: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Coverage {
    /// Bytes medidos: sin los excluidos.
    pub total_bytes: u64,
    pub classified_bytes: u64,
    /// Extensión sin clasificar y sus bytes, de mayor a menor.
    pub unclassified: Vec<(String, u64)>,
    /// Reglas de exclusión que casaron con algo, de más a menos bytes. Nunca se excluye en
    /// silencio: el CLI las imprime con su motivo.
    pub excluded: Vec<Excluded>,
}

#[derive(Debug, Clone, Default)]
pub struct CoverageOptions {
    /// Resuelve el `~/` de las reglas de ruta y de las exclusiones.
    pub home: Option<PathBuf>,
    /// La primera regla que casa con un fichero se lo queda.
    pub exclude: Vec<ExcludeRule>,
}

impl CoverageOptions {
    /// `$HOME` del entorno, las exclusiones indicadas (`--exclude`, van primero) y, si
    /// `defaults`, las de `[coverage_exclude]`. Falla si algún patrón no es válido.
    pub fn builtin(defaults: bool, extra: &[String]) -> Result<CoverageOptions, Error> {
        let mut exclude = Vec::new();
        for pattern in extra {
            PathPattern::parse(pattern)
                .map_err(|e| Error::Usage(format!("--exclude {pattern:?} inválido: {e}")))?;
            exclude.push(ExcludeRule {
                pattern: pattern.clone(),
                reason: "indicado con --exclude".to_string(),
            });
        }
        if defaults {
            exclude.extend(Catalog::builtin().default_excludes().iter().cloned());
        }
        Ok(CoverageOptions {
            home: env_home(),
            exclude,
        })
    }
}

/// Subcomando oculto `filetypes coverage <ruta>` sin exclusiones.
pub fn coverage(root: &Path) -> Result<Coverage, Error> {
    coverage_with(
        root,
        &CoverageOptions {
            home: env_home(),
            exclude: Vec::new(),
        },
    )
}

pub fn coverage_with(root: &Path, opts: &CoverageOptions) -> Result<Coverage, Error> {
    Catalog::builtin().coverage_with(root, opts)
}

fn read_head(path: &Path) -> Option<Vec<u8>> {
    let mut buf = vec![0u8; HEAD_LEN];
    let n = File::open(path).ok()?.read(&mut buf).ok()?;
    buf.truncate(n);
    Some(buf)
}
