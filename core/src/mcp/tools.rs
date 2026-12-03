//! Herramientas `crewdeck_*`: definiciones (nombre, esquema, anotaciones) y ejecución sobre el
//! mismo backend y contrato v1 que el CLI. El resultado lleva `structuredContent` con el
//! envoltorio v1 (igual que `--json`) y un texto breve en `content`.

use super::apply::{self, ApplyLock, Previews, CONFIRM_TEXT, PREVIEW_TTL};
use super::{args, limit, safety};
use crate::backend::mole;
use crate::backend::{self, Backend};
use crate::config::Config;
use crate::contract::*;
use crate::error::Error;
use crate::pkg::{self, CoreArgs};
use crate::{doctor, filetype};
use serde::Serialize;
use serde_json::{json, Map, Value};
use std::path::Path;
use std::sync::Mutex;
use std::time::Instant;

/// `schema_version` propio del catálogo de herramientas MCP (contracts/mcp.md). Sube cuando
/// se quita o cambia una herramienta o un argumento; añadir uno opcional no lo sube.
pub const MCP_SCHEMA_VERSION: u32 = 1;

/// Subdirectorios que `depth > 1` expande por nivel y total de análisis extra por llamada.
const FANOUT: usize = 5;
const MAX_EXPANSIONS: u8 = 10;
const MAX_DEPTH: i64 = 3;
const HEAD_BYTES: usize = 512;

pub struct Outcome {
    pub structured: Value,
    pub text: String,
    pub is_error: bool,
}

struct Done {
    envelope: Value,
    text: String,
    preview: Option<Value>,
}

pub struct Tools {
    cfg: Config,
    previews: Mutex<Previews>,
}

fn output_schema() -> Value {
    json!({
        "type": "object",
        "description": "Envoltorio del contrato v1 (contracts/v1.md): schema_version, kind, os y backend (solo comandos del backend), data o error. Puede llevar `mcp` con `truncated` y `preview`.",
        "properties": {
            "schema_version": {"type": "integer"},
            "kind": {"type": "string"}
        },
        "required": ["schema_version", "kind"]
    })
}

fn no_args() -> Value {
    json!({"type": "object", "properties": {}, "additionalProperties": false})
}

fn tool(name: &str, title: &str, description: &str, input: Value, read_only: bool) -> Value {
    json!({
        "name": name,
        "title": title,
        "description": description,
        "inputSchema": input,
        "outputSchema": output_schema(),
        "annotations": {
            "title": title,
            "readOnlyHint": read_only,
            "destructiveHint": !read_only,
            "idempotentHint": read_only,
            "openWorldHint": false
        }
    })
}

fn apply_schema() -> Value {
    json!({
        "type": "object",
        "properties": {
            "preview_id": {
                "type": "string",
                "minLength": 1,
                "maxLength": 64,
                "description": "preview_id returned by the matching preview tool (valid 30 minutes, single use)."
            },
            "confirm": {
                "type": "string",
                "maxLength": 32,
                "description": "Must be exactly the text APLICAR, and only after the user has seen the preview and agreed."
            }
        },
        "required": ["preview_id", "confirm"],
        "additionalProperties": false
    })
}

fn definitions(allow_apply: bool) -> Vec<Value> {
    let mut t = vec![
        tool(
            "crewdeck_status",
            "System status",
            "Read-only snapshot of this computer: host, uptime, CPU, memory, disks, battery and a health score (Mole `status`). Fast (seconds). Use it first to see how the machine is doing.",
            no_args(),
            true,
        ),
        tool(
            "crewdeck_analyze",
            "Disk usage of a path",
            "Read-only disk usage of a directory: its largest entries with sizes, file types and the largest files. Returns names and sizes only, never file contents. `path` must be an absolute path, `~/...` or relative to $HOME and must exist; sensitive locations (~/.ssh, ~/.gnupg, credentials, Crewdeck's own config) are refused. `depth` 2 or 3 also scans the 5 largest subdirectories per level (at most 10 extra scans) and nests them under `children`. A scan can take minutes (timeout 10 min).",
            json!({
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "minLength": 1,
                        "maxLength": safety::MAX_PATH_BYTES,
                        "description": "Directory to analyze: absolute, `~/...` or relative to $HOME."
                    },
                    "depth": {
                        "type": "integer",
                        "minimum": 1,
                        "maximum": MAX_DEPTH,
                        "description": "1 (default) lists only `path`; 2 or 3 expand the largest subdirectories."
                    }
                },
                "required": ["path"],
                "additionalProperties": false
            }),
            true,
        ),
        tool(
            "crewdeck_clean_preview",
            "Cleanup preview",
            "Dry run of the system cleanup: lists what `clean` would delete (caches, logs, leftovers) with bytes per item and the total. Deletes nothing. Slow: can take several minutes (timeout 20 min). Show the list and total to the user; this tool never frees space by itself.",
            no_args(),
            true,
        ),
        tool(
            "crewdeck_optimize_preview",
            "Optimization preview",
            "Dry run of the system optimization: lists the maintenance tasks `optimize` would run (rebuild caches, restart services...). Changes nothing. Can take a few minutes (timeout 10 min).",
            no_args(),
            true,
        ),
        tool(
            "crewdeck_software_list",
            "Installed software",
            "Read-only list of installed applications with size and last use (ids look like `app:<name>`). Crewdeck over MCP cannot uninstall software.",
            no_args(),
            true,
        ),
        tool(
            "crewdeck_core_status",
            "Mole package status",
            "Read-only: installed and previous Mole package versions, platform and configured source. Never touches the network and never installs or rolls back.",
            no_args(),
            true,
        ),
        tool(
            "crewdeck_doctor",
            "Installation diagnosis",
            "Read-only offline diagnosis of the Crewdeck installation (config, Mole, signatures, shim, dependencies). Returns one check per item with `ok`, `warn`, `error` or `skipped` and a hint to fix it.",
            no_args(),
            true,
        ),
        tool(
            "crewdeck_filetype",
            "Classify a file type",
            "Classifies a path or a bare extension with Crewdeck's file-type catalog (category, label, extension). Pure classification: the result never includes file contents. Give exactly one of `path` or `extension`.",
            json!({
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "minLength": 1,
                        "maxLength": safety::MAX_PATH_BYTES,
                        "description": "File or directory path. Classified by name; if it is a regular, non-sensitive file its first bytes may also be used to recognise executables, PDFs, databases and scripts."
                    },
                    "extension": {
                        "type": "string",
                        "minLength": 1,
                        "maxLength": 32,
                        "description": "Extension with or without the dot, e.g. `png` or `tar.gz`."
                    }
                },
                "oneOf": [{"required": ["path"]}, {"required": ["extension"]}],
                "additionalProperties": false
            }),
            true,
        ),
    ];
    if allow_apply {
        t.push(tool(
            "crewdeck_clean_apply",
            "Apply the cleanup",
            "DESTRUCTIVE: really deletes what `crewdeck_clean_preview` listed. Requires the `preview_id` from a preview made in this session less than 30 minutes ago and `confirm` = \"APLICAR\". Only call it after showing the preview to the user and getting an explicit yes. One use per preview, one apply at a time, every attempt is audited.",
            apply_schema(),
            false,
        ));
        t.push(tool(
            "crewdeck_optimize_apply",
            "Apply the optimization",
            "DESTRUCTIVE: really runs the tasks `crewdeck_optimize_preview` listed. Requires the `preview_id` from a preview made in this session less than 30 minutes ago and `confirm` = \"APLICAR\". Only call it after showing the preview to the user and getting an explicit yes. One use per preview, one apply at a time, every attempt is audited.",
            apply_schema(),
            false,
        ));
    }
    t
}

fn to_value<T: Serialize>(v: &T) -> Result<Value, Error> {
    serde_json::to_value(v).map_err(|e| Error::Internal(e.to_string()))
}

fn backend_envelope<T: Serialize>(kind: &str, data: &T) -> Result<Value, Error> {
    to_value(&Envelope::ok(kind, data).with_backend(Os::current(), BackendKind::Mole))
}

fn plain_envelope<T: Serialize>(kind: &str, data: &T) -> Result<Value, Error> {
    to_value(&Envelope::ok(kind, data))
}

fn bytes_text(n: u64) -> String {
    const U: [&str; 5] = ["B", "KB", "MB", "GB", "TB"];
    let mut x = n as f64;
    let mut i = 0;
    while x >= 1024.0 && i < U.len() - 1 {
        x /= 1024.0;
        i += 1;
    }
    if i == 0 {
        format!("{n} B")
    } else {
        format!("{x:.1} {}", U[i])
    }
}

fn count(v: &Value, key: &str) -> usize {
    v["data"][key].as_array().map_or(0, Vec::len)
}

fn expand(b: &dyn Backend, v: &mut Value, depth: i64, budget: &mut u8) {
    let Some(entries) = v.get_mut("entries").and_then(Value::as_array_mut) else {
        return;
    };
    let mut dirs: Vec<usize> = entries
        .iter()
        .enumerate()
        .filter(|(_, e)| e["is_dir"] == json!(true) && e["mounted"] != json!(true))
        .map(|(i, _)| i)
        .collect();
    dirs.sort_by_key(|&i| std::cmp::Reverse(entries[i]["size_bytes"].as_u64().unwrap_or(0)));
    for i in dirs.into_iter().take(FANOUT) {
        if *budget == 0 || mole::cancel_requested() {
            break;
        }
        let Some(p) = entries[i]["path"].as_str().map(String::from) else {
            continue;
        };
        let is_link = std::fs::symlink_metadata(&p).is_ok_and(|m| m.file_type().is_symlink());
        let Ok(real) = safety::resolve_existing(&p) else {
            continue;
        };
        if is_link {
            continue;
        }
        *budget -= 1;
        let Ok(report) = b.analyze(&real) else {
            continue;
        };
        let Ok(mut child) = to_value(&report) else {
            continue;
        };
        if depth > 2 {
            expand(b, &mut child, depth - 1, budget);
        }
        entries[i]["children"] = child["entries"].take();
    }
}

/// Primeros bytes de un fichero normal. `path` ya viene canonizado y comprobado.
fn head_of(path: &Path) -> Option<Vec<u8>> {
    use std::io::Read;
    if !std::fs::metadata(path).ok()?.is_file() {
        return None;
    }
    let mut buf = vec![0u8; HEAD_BYTES];
    let n = std::fs::File::open(path).ok()?.read(&mut buf).ok()?;
    buf.truncate(n);
    Some(buf)
}

fn home() -> Result<std::path::PathBuf, Error> {
    std::env::var_os("HOME")
        .filter(|h| !h.is_empty())
        .map(std::path::PathBuf::from)
        .ok_or_else(|| Error::Usage("HOME no está definido".to_string()))
}

fn classify_input(args: &Value) -> Result<Done, Error> {
    let (name, is_dir, kind, input) = if let Some(ext) = args["extension"].as_str() {
        let ext = ext.trim_start_matches('.');
        if ext.is_empty()
            || !ext
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_' | '+'))
        {
            return Err(Error::Usage(
                "`extension` solo admite letras, dígitos, `.`, `-`, `_` y `+`".to_string(),
            ));
        }
        let name = format!("file.{ext}");
        let kind = filetype::classify(&name, false, None);
        (name, false, kind, json!({"extension": ext}))
    } else {
        let raw = args["path"].as_str().unwrap_or_default();
        let home = home()?;
        let lex = safety::lexical(raw, &home)?;
        let trailing_slash = raw.ends_with('/');
        // Solo se lee lo que resuelve (sin enlaces) a una ruta permitida: la misma regla que `analyze`.
        let real = safety::resolve_existing_in(raw, &home).ok();
        let meta = std::fs::symlink_metadata(&lex.path).ok();
        let is_dir = trailing_slash
            || meta.as_ref().is_some_and(|m| m.is_dir())
            || real.as_ref().is_some_and(|r| r.is_dir());
        let head = match &real {
            Some(r) if !is_dir => head_of(r),
            _ => None,
        };
        let kind = filetype::classify_path(&lex.path, is_dir, head.as_deref());
        let name = lex
            .path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        (name, is_dir, kind, json!({"path": raw}))
    };
    let text = match &kind.label {
        Some(l) => format!("{name}: {} ({l})", kind.category),
        None => format!("{name}: {}", kind.category),
    };
    let data = json!({"input": input, "name": name, "is_dir": is_dir, "kind": kind});
    Ok(Done {
        envelope: plain_envelope("filetype", &data)?,
        text,
        preview: None,
    })
}

impl Tools {
    pub fn new(cfg: Config) -> Tools {
        Tools {
            cfg,
            previews: Mutex::new(Previews::default()),
        }
    }

    pub fn list(&self) -> Vec<Value> {
        definitions(self.cfg.mcp.allow_apply)
    }

    pub fn has(&self, name: &str) -> bool {
        self.list().iter().any(|t| t["name"] == name)
    }

    fn backend(&self) -> Result<Box<dyn Backend>, Error> {
        backend::current(&self.cfg)
    }

    /// Ejecuta una herramienta que ya se sabe publicada (`has`). Los fallos de la herramienta
    /// vuelven como `Outcome` con `is_error` (MCP: `isError`), nunca como error de protocolo.
    pub fn call(&self, name: &str, args: &Value) -> Outcome {
        let schema = self
            .list()
            .into_iter()
            .find(|t| t["name"] == name)
            .map(|t| t["inputSchema"].clone())
            .unwrap_or(Value::Null);
        let empty = json!({});
        let args = if args.is_null() { &empty } else { args };
        let result = match args::validate(&schema, args) {
            Err(m) => {
                if name.ends_with("_apply") {
                    let _ = apply::audit(
                        "rejected",
                        name,
                        None,
                        json!({"reason": "argumentos inválidos"}),
                    );
                }
                Err(Error::Usage(format!("argumentos inválidos: {m}")))
            }
            Ok(()) => self.run(name, args),
        };
        match result {
            Ok(done) => self.finish(done),
            Err(e) => Outcome {
                structured: serde_json::to_value(Envelope::failure(e.body()))
                    .unwrap_or(Value::Null),
                text: format!("Error ({}): {e}", e.kind()),
                is_error: true,
            },
        }
    }

    fn finish(&self, done: Done) -> Outcome {
        let cfg = &self.cfg.mcp;
        let (mut env, notes) = limit::truncate(&done.envelope, cfg.max_items, cfg.max_bytes);
        let mut meta = Map::new();
        let mut text = done.text;
        if !notes.is_empty() {
            text.push_str(" Listas recortadas (ver mcp.truncated).");
            meta.insert("truncated".into(), Value::Array(notes));
        }
        if let Some(p) = done.preview {
            meta.insert("preview".into(), p);
        }
        if !meta.is_empty() {
            env["mcp"] = Value::Object(meta);
        }
        Outcome {
            structured: env,
            text,
            is_error: false,
        }
    }

    fn run(&self, name: &str, args: &Value) -> Result<Done, Error> {
        match name {
            "crewdeck_status" => {
                let r = self.backend()?.status()?;
                let v = backend_envelope("status", &r)?;
                let text = format!(
                    "Estado de {}: salud {}, {} s encendido.",
                    v["data"]["host"].as_str().unwrap_or("?"),
                    v["data"]["health_score"]
                        .as_u64()
                        .map_or("sin dato".to_string(), |s| format!("{s}/100")),
                    v["data"]["uptime_seconds"].as_u64().unwrap_or(0)
                );
                Ok(Done {
                    envelope: v,
                    text,
                    preview: None,
                })
            }
            "crewdeck_analyze" => {
                let path = safety::resolve_existing(args["path"].as_str().unwrap_or_default())?;
                let depth = args["depth"].as_i64().unwrap_or(1);
                let b = self.backend()?;
                let r = b.analyze(&path)?;
                let mut data = to_value(&r)?;
                if depth > 1 {
                    expand(b.as_ref(), &mut data, depth, &mut { MAX_EXPANSIONS });
                }
                let v = backend_envelope("analyze", &data)?;
                let text = format!(
                    "{}: {}, {} entradas.",
                    data["path"].as_str().unwrap_or("?"),
                    bytes_text(data["total_bytes"].as_u64().unwrap_or(0)),
                    data["entries"].as_array().map_or(0, Vec::len)
                );
                Ok(Done {
                    envelope: v,
                    text,
                    preview: None,
                })
            }
            "crewdeck_clean_preview" => {
                let r = self.backend()?.clean(false)?;
                self.preview_done("clean", "crewdeck_clean_apply", &r)
            }
            "crewdeck_optimize_preview" => {
                let r = self.backend()?.optimize(false)?;
                self.preview_done("optimize", "crewdeck_optimize_apply", &r)
            }
            "crewdeck_software_list" => {
                let r = self.backend()?.software(false, &[])?;
                let v = backend_envelope("software", &r)?;
                let text = format!("{} aplicaciones instaladas.", count(&v, "items"));
                Ok(Done {
                    envelope: v,
                    text,
                    preview: None,
                })
            }
            "crewdeck_core_status" => {
                let args = CoreArgs {
                    offline: true,
                    ..CoreArgs::default()
                };
                let r = pkg::status(&self.cfg, &args)?;
                let text = match &r.installed {
                    Some(i) => {
                        format!("Mole {} instalado (paquete {}).", i.mole_version, i.version)
                    }
                    None => "Mole no está instalado.".to_string(),
                };
                Ok(Done {
                    envelope: plain_envelope("core_status", &r)?,
                    text,
                    preview: None,
                })
            }
            "crewdeck_doctor" => {
                let r = doctor::run(&self.cfg, false, None)?;
                let text = format!(
                    "Doctor: {} ok, {} avisos, {} errores.",
                    r.summary.ok, r.summary.warn, r.summary.error
                );
                Ok(Done {
                    envelope: plain_envelope("doctor", &r)?,
                    text,
                    preview: None,
                })
            }
            "crewdeck_filetype" => classify_input(args),
            "crewdeck_clean_apply" => self.apply("clean", "crewdeck_clean_apply", args),
            "crewdeck_optimize_apply" => self.apply("optimize", "crewdeck_optimize_apply", args),
            other => Err(Error::Internal(format!(
                "herramienta sin implementar: {other}"
            ))),
        }
    }

    fn preview_done(
        &self,
        command: &'static str,
        apply_tool: &str,
        r: &ActionReport,
    ) -> Result<Done, Error> {
        let v = backend_envelope(command, r)?;
        let mut text = format!(
            "Vista previa de {command}: {} elementos, {}. No se ha cambiado nada.",
            r.items().len(),
            r.total_bytes()
                .map_or("tamaño desconocido".to_string(), bytes_text)
        );
        let preview = if self.cfg.mcp.allow_apply {
            let id = self
                .previews
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .issue(command, Instant::now())?;
            text.push_str(&format!(
                " Para aplicarla: `{apply_tool}` con preview_id {id} y confirm \"{CONFIRM_TEXT}\", solo si el usuario acepta."
            ));
            Some(json!({
                "preview_id": id,
                "expires_in_seconds": PREVIEW_TTL.as_secs(),
                "apply_tool": apply_tool,
                "confirm": CONFIRM_TEXT,
                "note": "Muestra al usuario los elementos y el total de esta vista previa antes de aplicar."
            }))
        } else {
            None
        };
        Ok(Done {
            envelope: v,
            text,
            preview,
        })
    }

    fn apply(&self, command: &'static str, tool: &str, args: &Value) -> Result<Done, Error> {
        let id = args["preview_id"].as_str().unwrap_or_default();
        let reject = |reason: &str| {
            let _ = apply::audit("rejected", tool, Some(id), json!({"reason": reason}));
            Err(Error::Usage(reason.to_string()))
        };
        if args["confirm"].as_str() != Some(CONFIRM_TEXT) {
            return reject(&format!(
                "`confirm` debe ser exactamente «{CONFIRM_TEXT}» y solo tras el visto bueno del usuario"
            ));
        }
        let _lock = ApplyLock::acquire()?;
        let consumed = self
            .previews
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .consume(id, command, Instant::now());
        if let Err(r) = consumed {
            return reject(r.reason());
        }
        // Sin registro no se aplica nada.
        apply::audit("started", tool, Some(id), json!({}))?;
        let run = || -> Result<ActionReport, Error> {
            let b = self.backend()?;
            if command == "clean" {
                b.clean(true)
            } else {
                b.optimize(true)
            }
        };
        match run() {
            Ok(r) => {
                let n = |s: ItemStatus| r.items().iter().filter(|i| i.status == s).count();
                let _ = apply::audit(
                    "finished",
                    tool,
                    Some(id),
                    json!({
                        "outcome": "ok",
                        "items": r.items().len(),
                        "done": n(ItemStatus::Done),
                        "skipped": n(ItemStatus::Skipped),
                        "failed": n(ItemStatus::Failed),
                        "total_bytes": r.total_bytes(),
                    }),
                );
                let text = format!(
                    "{command} aplicado: {} hechos, {} omitidos, {} fallidos.",
                    n(ItemStatus::Done),
                    n(ItemStatus::Skipped),
                    n(ItemStatus::Failed)
                );
                Ok(Done {
                    envelope: backend_envelope(command, &r)?,
                    text,
                    preview: None,
                })
            }
            Err(e) => {
                let _ = apply::audit(
                    "finished",
                    tool,
                    Some(id),
                    json!({"outcome": "error", "error_kind": e.kind()}),
                );
                Err(e)
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn apply_tools_only_exist_when_allowed() {
        let names = |allow| -> Vec<String> {
            definitions(allow)
                .iter()
                .map(|t| t["name"].as_str().unwrap().to_string())
                .collect()
        };
        assert!(!names(false).iter().any(|n| n.ends_with("_apply")));
        assert_eq!(names(false).len(), 8);
        assert!(names(true).contains(&"crewdeck_clean_apply".to_string()));
        assert!(names(true).contains(&"crewdeck_optimize_apply".to_string()));
        assert_eq!(names(true).len(), 10);
    }

    #[test]
    fn annotations_match_destructiveness() {
        for t in definitions(true) {
            let apply = t["name"].as_str().unwrap().ends_with("_apply");
            assert_eq!(t["annotations"]["readOnlyHint"], !apply, "{}", t["name"]);
            assert_eq!(t["annotations"]["destructiveHint"], apply, "{}", t["name"]);
            assert_eq!(t["inputSchema"]["type"], "object");
            assert_eq!(t["inputSchema"]["additionalProperties"], false);
            assert!(t["description"].as_str().unwrap().len() > 40);
        }
    }

    #[test]
    fn bytes_are_human_readable() {
        assert_eq!(bytes_text(12), "12 B");
        assert_eq!(bytes_text(2048), "2.0 KB");
        assert_eq!(bytes_text(3 * 1024 * 1024 * 1024), "3.0 GB");
    }
}
