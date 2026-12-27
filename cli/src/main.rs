//! CLI de Crewdeck. Salida: `--json` imprime un envoltorio por stdout (contracts/v1.md); sin él,
//! los comandos del backend delegan en la TUI de Mole (T-04) y `core`/`doctor` imprimen texto.

use clap::{Parser, Subcommand};
use crewdeck_core::backend::{self, Cmd};
use crewdeck_core::config::Config;
use crewdeck_core::contract::*;
use crewdeck_core::error::{current_euid, refuse_root_for, Error};
use crewdeck_core::pkg::upstream::display_version;
use crewdeck_core::pkg::{self, CoreArgs};
use crewdeck_core::privileged;
use crewdeck_core::snapshots::{self, SnapshotsReport};
use crewdeck_core::{doctor, filetype};
use serde::Serialize;
use std::ffi::OsString;
use std::io::Write;
use std::path::PathBuf;

mod software_cmd;

#[derive(Parser, Debug)]
#[command(
    name = "crewdeck",
    about = "Mantenimiento del sistema sobre Mole",
    disable_version_flag = true
)]
struct Cli {
    /// Salida JSON del contrato v1.
    #[arg(long, global = true)]
    json: bool,
    /// Ruta de config.toml (por defecto ~/.config/crewdeck/config.toml).
    #[arg(long, global = true, value_name = "PATH")]
    config: Option<PathBuf>,
    /// Versión de crewdeck y del Mole instalado.
    #[arg(short = 'V', long)]
    version: bool,
    #[command(subcommand)]
    command: Option<Command>,
}

#[derive(Subcommand, Debug)]
enum Command {
    /// Estado del sistema.
    Status,
    /// Uso de disco de una ruta (por defecto $HOME).
    Analyze { path: Option<PathBuf> },
    /// Limpieza: vista previa; con --apply la ejecuta.
    Clean {
        #[arg(long)]
        apply: bool,
        /// Con --apply: tareas a hacer como administrador (macOS muestra su diálogo).
        #[arg(long, value_name = "ID", num_args = 1..)]
        admin: Vec<String>,
    },
    /// Apps instaladas: vista previa; con --apply desinstala los ids indicados (app:<nombre>).
    /// Subcomandos `leftovers` y `uninstall`: desinstalar con restos a la Papelera (v1.md §5.5).
    #[command(args_conflicts_with_subcommands = true)]
    Software {
        #[arg(long)]
        apply: bool,
        #[arg(requires = "apply")]
        ids: Vec<String>,
        #[command(subcommand)]
        action: Option<software_cmd::SoftwareCommand>,
    },
    /// Optimización: vista previa; con --apply la ejecuta.
    Optimize {
        #[arg(long)]
        apply: bool,
        /// Con --apply: tareas a hacer como administrador (macOS muestra su diálogo).
        #[arg(long, value_name = "ID", num_args = 1..)]
        admin: Vec<String>,
    },
    /// Instantáneas locales de Time Machine (macOS): las lista; con --apply borra las indicadas.
    Snapshots {
        /// Fechas a borrar (`AAAA-MM-DD-HHMMSS`, las que da la lista).
        #[arg(requires = "apply")]
        dates: Vec<String>,
        #[arg(long)]
        apply: bool,
        /// Con --apply: el texto literal BORRAR.
        #[arg(long, value_name = "TEXTO")]
        confirm: Option<String>,
    },
    /// Paquete de Mole instalado.
    Core {
        #[command(subcommand)]
        command: CoreCommand,
    },
    /// Diagnóstico de solo lectura.
    Doctor {
        #[arg(long)]
        online: bool,
        #[arg(long, value_name = "ORIGEN")]
        from: Option<String>,
    },
    /// Servidor MCP por stdio para agentes de IA (docs/mcp.md). Solo habla JSON-RPC por stdout.
    Mcp,
    #[command(hide = true)]
    Filetypes {
        #[command(subcommand)]
        command: FiletypesCommand,
    },
}

#[derive(Subcommand, Debug)]
enum CoreCommand {
    /// Versión instalada, anterior y disponible.
    Status {
        #[arg(long, value_name = "ORIGEN")]
        from: Option<String>,
        #[arg(long)]
        offline: bool,
    },
    /// Instala Mole: en macOS, la última release oficial de tw93/Mole con los parches de
    /// Crewdeck aplicados aquí; con --from, un paquete firmado de Crewdeck.
    Update {
        /// Origen: `github:tw93/Mole` (por defecto en macOS), `github:<dueño>/<repo>`, carpeta o URL.
        #[arg(long, value_name = "ORIGEN")]
        from: Option<String>,
        /// Versión a instalar: un tag (`V1.75.0`) o la versión de un paquete propio.
        #[arg(long, value_name = "VERSION")]
        version: Option<String>,
        #[arg(long)]
        reinstall: bool,
        /// Instala un tag de Mole que Crewdeck no ha probado (no está en `series.json`): sin él se
        /// rechaza. Su código solo está protegido por TLS y por el SHA256SUMS del mismo release.
        #[arg(long, value_name = "TAG", conflicts_with = "check")]
        allow_untested_tag: Option<String>,
        /// Solo consulta el origen (una petición a la API) y dice si hay versión nueva.
        #[arg(long, conflicts_with_all = ["version", "reinstall"])]
        check: bool,
    },
    /// Vuelve a la versión anterior.
    Rollback,
}

#[derive(Subcommand, Debug)]
enum FiletypesCommand {
    /// Mide qué parte de los bytes de una ruta clasifica el clasificador de tipos.
    Coverage {
        path: PathBuf,
        /// No cuenta lo que case con este patrón (`~/…`, `/…` o `**/…`; `**` y `*` como
        /// comodines). Se puede repetir. Lo excluido se imprime con su motivo.
        #[arg(long, value_name = "GLOB")]
        exclude: Vec<String>,
        /// No aplica las exclusiones por defecto (cachés conocidas de `[coverage_exclude]`).
        #[arg(long)]
        no_default_excludes: bool,
    },
}

fn main() {
    let code = run(
        std::env::args_os(),
        current_euid(),
        &mut std::io::stdout(),
        &mut std::io::stderr(),
    );
    std::process::exit(code);
}

fn run<I, T>(args: I, euid: u32, out: &mut dyn Write, err: &mut dyn Write) -> i32
where
    I: IntoIterator<Item = T>,
    T: Into<OsString> + Clone,
{
    let args: Vec<OsString> = args.into_iter().map(Into::into).collect();
    let wants_json = args.iter().any(|a| a == "--json");
    let cli = match Cli::try_parse_from(&args) {
        Ok(cli) => cli,
        Err(e) => {
            if e.use_stderr() && wants_json {
                return fail(Error::Usage(e.to_string()), true, out, err);
            }
            let _ = if e.use_stderr() {
                write!(err, "{e}")
            } else {
                write!(out, "{e}")
            };
            return e.exit_code();
        }
    };
    match dispatch(&cli, euid, out) {
        Ok(code) => code,
        Err(e) => fail(e, cli.json, out, err),
    }
}

fn fail(e: Error, json: bool, out: &mut dyn Write, err: &mut dyn Write) -> i32 {
    if json {
        let _ = writeln!(
            out,
            "{}",
            serde_json::to_string(&Envelope::failure(e.body())).unwrap()
        );
    } else {
        let _ = writeln!(err, "crewdeck: {e}");
    }
    e.exit_code()
}

fn render_snapshots(r: &SnapshotsReport) -> String {
    let mut l: Vec<String> = r
        .items
        .iter()
        .map(|i| match &i.detail {
            Some(d) => format!("{}  {:?} ({d})", i.date, i.status),
            None => format!("{}  {:?}", i.date, i.status),
        })
        .collect();
    if l.is_empty() {
        l.push("No hay instantáneas locales".to_string());
    }
    l.join("\n")
}

fn write_line(out: &mut dyn Write, line: &str) -> Result<(), Error> {
    writeln!(out, "{line}").map_err(|e| Error::Internal(e.to_string()))
}

fn to_json<T: Serialize>(env: &Envelope<T>) -> Result<String, Error> {
    serde_json::to_string(env).map_err(|e| Error::Internal(e.to_string()))
}

/// `core` y `doctor`: envoltorio (`--json`) o texto humano; devuelve `code`.
fn emit<T: Serialize>(
    out: &mut dyn Write,
    json: bool,
    kind: &str,
    data: T,
    human: impl FnOnce(&T) -> String,
    code: i32,
) -> Result<i32, Error> {
    let line = if json {
        to_json(&Envelope::ok(kind, data))?
    } else {
        human(&data)
    };
    write_line(out, &line)?;
    Ok(code)
}

/// Comandos del backend con `--json` (sin él delegan en la TUI de Mole): llevan `os` y `backend`.
fn emit_backend<T: Serialize>(
    out: &mut dyn Write,
    kind: &str,
    data: T,
    code: i32,
) -> Result<i32, Error> {
    let env = Envelope::ok(kind, data).with_backend(Os::current(), BackendKind::Mole);
    write_line(out, &to_json(&env)?)?;
    Ok(code)
}

fn dispatch(cli: &Cli, euid: u32, out: &mut dyn Write) -> Result<i32, Error> {
    if cli.version {
        let cfg = Config::load(cli.config.as_deref()).unwrap_or_default();
        writeln!(out, "{}", version_text(&cfg)).map_err(|e| Error::Internal(e.to_string()))?;
        return Ok(0);
    }
    // P-10: antes de cualquier subcomando.
    refuse_root_for(euid)?;
    let command = cli
        .command
        .as_ref()
        .ok_or_else(|| Error::Usage("falta un subcomando (prueba --help)".to_string()))?;
    let loaded = Config::load(cli.config.as_deref());
    let json = cli.json;
    // `doctor` es el único que informa de una config inválida en vez de abortar (v1.md §8).
    if let Command::Doctor { online, from } = command {
        let report = doctor::run_loaded(loaded, *online, from.as_deref())?;
        let code = doctor::exit_code(&report);
        return emit(out, json, "doctor", report, render_doctor, code);
    }
    let cfg = loaded?;

    match command {
        Command::Status => {
            let b = backend::current(&cfg)?;
            if !json {
                return b.interactive(Cmd::Status, false, None);
            }
            emit_backend(out, "status", b.status()?, 0)
        }
        Command::Analyze { path } => {
            let path = match path {
                Some(p) => p.clone(),
                None => home_dir()?,
            };
            let b = backend::current(&cfg)?;
            if !json {
                return b.interactive(Cmd::Analyze, false, Some(&path));
            }
            emit_backend(out, "analyze", b.analyze(&path)?, 0)
        }
        Command::Clean { apply, admin } => {
            privileged::validate("clean", admin, *apply)?;
            let b = backend::current(&cfg)?;
            if !json {
                return b.interactive(Cmd::Clean, *apply, None);
            }
            let r = b.clean(*apply)?;
            let r = if *apply {
                privileged::apply(r, admin)
            } else {
                privileged::preview("clean", r)
            };
            let code = r.exit_code();
            emit_backend(out, "clean", r, code)
        }
        Command::Software {
            action: Some(action),
            ..
        } => software_cmd::run(action, json, out),
        Command::Software {
            action: None,
            apply,
            ids,
        } => {
            if *apply && ids.is_empty() {
                return Err(Error::Usage(
                    "software --apply necesita al menos un id (app:<nombre>)".to_string(),
                ));
            }
            let b = backend::current(&cfg)?;
            if !json {
                if *apply {
                    return backend::human_software_apply(b.as_ref(), ids, out);
                }
                return b.interactive(Cmd::Software, false, None);
            }
            let r = b.software(*apply, ids)?;
            let code = r.exit_code();
            emit_backend(out, "software", r, code)
        }
        Command::Optimize { apply, admin } => {
            privileged::validate("optimize", admin, *apply)?;
            let b = backend::current(&cfg)?;
            if !json {
                return b.interactive(Cmd::Optimize, *apply, None);
            }
            let r = b.optimize(*apply)?;
            let r = if *apply {
                privileged::apply(r, admin)
            } else {
                privileged::preview("optimize", r)
            };
            let code = r.exit_code();
            emit_backend(out, "optimize", r, code)
        }
        Command::Snapshots {
            dates,
            apply,
            confirm,
        } => {
            let r = snapshots::run(dates, *apply, confirm.as_deref())?;
            let code = r.exit_code();
            emit(out, json, "snapshots", r, render_snapshots, code)
        }
        Command::Core { command } => match command {
            CoreCommand::Status { from, offline } => {
                let args = CoreArgs {
                    from: from.clone(),
                    offline: *offline,
                    ..CoreArgs::default()
                };
                emit(
                    out,
                    json,
                    "core_status",
                    pkg::status(&cfg, &args)?,
                    render_core_status,
                    0,
                )
            }
            CoreCommand::Update {
                from,
                version,
                reinstall,
                allow_untested_tag,
                check,
            } => {
                if *check {
                    let args = CoreArgs {
                        from: from.clone(),
                        ..CoreArgs::default()
                    };
                    return emit(
                        out,
                        json,
                        "core_status",
                        pkg::status(&cfg, &args)?,
                        render_core_check,
                        0,
                    );
                }
                let args = CoreArgs {
                    from: from.clone(),
                    version: version.clone(),
                    reinstall: *reinstall,
                    offline: false,
                    allow_untested_tag: allow_untested_tag.clone(),
                };
                emit(
                    out,
                    json,
                    "core_update",
                    pkg::update(&cfg, &args)?,
                    render_core_update,
                    0,
                )
            }
            CoreCommand::Rollback => emit(
                out,
                json,
                "core_rollback",
                pkg::rollback(&cfg)?,
                render_core_rollback,
                0,
            ),
        },
        Command::Doctor { .. } => unreachable!("doctor se atiende antes"),
        // El protocolo usa el stdin/stdout reales del proceso (el hilo de trabajo escribe en
        // ellos), no el `out` de `run`; por eso no hay prueba unitaria aquí: `cli/tests/mcp.rs`.
        Command::Mcp => {
            eprintln!(
                "crewdeck mcp: listo por stdio (MCP {})",
                crewdeck_core::mcp::SUPPORTED_VERSIONS[0]
            );
            crewdeck_core::mcp::serve(cfg, std::io::stdin().lock(), std::io::stdout())?;
            Ok(0)
        }
        Command::Filetypes {
            command:
                FiletypesCommand::Coverage {
                    path,
                    exclude,
                    no_default_excludes,
                },
        } => {
            let opts = filetype::CoverageOptions::builtin(!*no_default_excludes, exclude)?;
            let c = filetype::coverage_with(path, &opts)?;
            let io = |e: std::io::Error| Error::Internal(e.to_string());
            writeln!(
                out,
                "{} de {} bytes clasificados",
                c.classified_bytes, c.total_bytes
            )
            .map_err(io)?;
            for (ext, bytes) in &c.unclassified {
                writeln!(out, "{bytes}\t{ext}").map_err(io)?;
            }
            // Nunca en silencio: cada exclusión que casó, con sus bytes y su motivo.
            let (bytes, files) = c
                .excluded
                .iter()
                .fold((0u64, 0u64), |(b, f), e| (b + e.bytes, f + e.files));
            if !c.excluded.is_empty() {
                writeln!(
                    out,
                    "# excluidos del total: {bytes} bytes en {files} ficheros"
                )
                .map_err(io)?;
            }
            for e in &c.excluded {
                writeln!(
                    out,
                    "# excluido\t{}\t{} ficheros\t{}\t{}",
                    e.bytes, e.files, e.pattern, e.reason
                )
                .map_err(io)?;
            }
            Ok(0)
        }
    }
}

/// P-03: `analyze` sin ruta analiza `$HOME`.
fn home_dir() -> Result<PathBuf, Error> {
    std::env::var_os("HOME")
        .filter(|h| !h.is_empty())
        .map(PathBuf::from)
        .ok_or_else(|| Error::Usage("HOME no está definido: indica una ruta".to_string()))
}

/// C-19.
fn version_text(cfg: &Config) -> String {
    let head = format!(
        "crewdeck {} (schema {})",
        env!("CARGO_PKG_VERSION"),
        SCHEMA_VERSION
    );
    let mole = match pkg::installed(cfg) {
        Ok(Some(i)) => {
            let p = Platform::current();
            format!(
                "Mole {} ({}), paquete {}, {}-{}",
                i.mole_version,
                i.mole_commit.chars().take(7).collect::<String>(),
                i.version,
                p.os,
                p.arch
            )
        }
        Ok(None) => "Mole: no instalado (crewdeck core update)".to_string(),
        Err(e) => format!("Mole: no se pudo leer la instalación ({})", e.kind()),
    };
    format!("{head}\n{mole}")
}

fn render_installed(label: &str, i: &Option<Installed>) -> String {
    match i {
        Some(i) => format!(
            "{label}: {} (Mole {}, {}, {}), origen {}, parches {}, firma {}, en {}",
            display_version(&i.version),
            i.mole_version,
            i.mole_ref,
            i.mole_commit.chars().take(7).collect::<String>(),
            i.origin.as_deref().unwrap_or("paquete de Crewdeck"),
            if i.patches.is_empty() {
                "ninguno".to_string()
            } else {
                i.patches.join(", ")
            },
            i.signature,
            i.path
        ),
        None => format!("{label}: ninguna"),
    }
}

fn render_core_status(s: &CoreStatus) -> String {
    let mut l = vec![format!("Plataforma: {}-{}", s.platform.os, s.platform.arch)];
    l.push(render_installed("Instalada", &s.installed));
    l.push(render_installed("Anterior", &s.previous));
    l.push(match &s.source {
        Some(o) => format!("Origen: {} ({})", o.location, o.from),
        None => "Origen: ninguno (usa --from o core_source)".to_string(),
    });
    l.push(match (&s.available.version, s.available.checked) {
        (Some(v), true) => format!(
            "Disponible: {}{}",
            display_version(v),
            match s.available.newer {
                Some(true) => " (más nueva)",
                Some(false) => " (al día)",
                None => "",
            }
        ),
        (_, true) => "Disponible: no se pudo consultar".to_string(),
        _ => "Disponible: sin consultar".to_string(),
    });
    if let Some(e) = &s.available.error {
        l.push(format!("Error del origen: {e}"));
    }
    l.join("\n")
}

fn render_core_update(u: &CoreUpdate) -> String {
    let what = match u.result {
        UpdateResult::Updated => "actualizado",
        UpdateResult::AlreadyCurrent => "ya estaba al día",
        UpdateResult::Reinstalled => "reinstalado",
    };
    let origin =
        u.to.origin
            .as_deref()
            .map_or(String::new(), |o| format!(", origen {o}"));
    format!(
        "Mole {what}: {} (firma {}{origin})",
        display_version(&u.to.version),
        u.signature
    )
}

fn render_core_check(s: &CoreStatus) -> String {
    let mut text = render_core_status(s);
    text.push_str("\nSolo consulta: no se ha descargado ni instalado nada.");
    if s.available.newer == Some(true) && s.available.compatible == Some(true) {
        text.push_str(" Hay versión nueva: `crewdeck core update`.");
    }
    text
}

fn render_core_rollback(r: &CoreRollback) -> String {
    format!("Mole revertido: {} -> {}", r.from.version, r.to.version)
}

fn render_doctor(r: &DoctorReport) -> String {
    let mut l = Vec::new();
    let mut hints = Vec::new();
    for c in &r.checks {
        let tag = match c.status {
            CheckStatus::Ok => "OK",
            CheckStatus::Warn => "AVISO",
            CheckStatus::Error => "ERROR",
            CheckStatus::Skipped => "OMITIDA",
        };
        l.push(format!(
            "{tag:<8}{:<22}{}",
            c.id,
            c.detail.as_deref().unwrap_or("")
        ));
        if let Some(h) = &c.hint {
            hints.push(format!("  {}: {h}", c.id));
        }
    }
    if !hints.is_empty() {
        l.push("Pistas:".to_string());
        l.extend(hints);
    }
    l.join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Aísla el proceso de la máquina: `HOME`, `XDG_*` y `CREWDECK_*` apuntan a un directorio
    /// vacío (sin `<datos>` ni config reales). Se ejecuta una vez, antes de cualquier `run`.
    fn isolate() {
        static ONCE: std::sync::Once = std::sync::Once::new();
        ONCE.call_once(|| {
            let home =
                std::env::temp_dir().join(format!("crewdeck-cli-home-{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&home);
            std::fs::create_dir_all(&home).unwrap();
            std::env::set_var("HOME", &home);
            std::env::set_var("XDG_DATA_HOME", home.join("data"));
            std::env::set_var("XDG_CONFIG_HOME", home.join("config"));
            for k in [
                "CREWDECK_MOLE",
                "CREWDECK_GITHUB_API",
                "CREWDECK_GITHUB_TOKEN",
            ] {
                std::env::remove_var(k);
            }
        });
    }

    /// `--config` apunta a un fichero inexistente: valores por defecto, sin depender de `$HOME`.
    fn go(euid: u32, args: &[&str]) -> (i32, String, String) {
        isolate();
        let mut argv = vec!["crewdeck", "--config", "/nonexistent/crewdeck.toml"];
        argv.extend_from_slice(args);
        let (mut out, mut err) = (Vec::new(), Vec::new());
        let code = run(argv, euid, &mut out, &mut err);
        (
            code,
            String::from_utf8(out).unwrap(),
            String::from_utf8(err).unwrap(),
        )
    }

    fn error_kind(out: &str) -> String {
        let v: serde_json::Value = serde_json::from_str(out).unwrap();
        assert_eq!(v["schema_version"], 1);
        assert_eq!(v["kind"], "error");
        v["error"]["kind"].as_str().unwrap().to_string()
    }

    /// `--config` con un `mole_path` que no existe: sin Mole, sin depender de lo que haya
    /// instalado en la máquina que corre los tests.
    fn go_without_mole(args: &[&str]) -> (i32, String, String) {
        isolate();
        let dir = std::env::temp_dir().join(format!("crewdeck-cli-nomole-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("config.toml");
        std::fs::write(&file, "mole_path = \"/nonexistent/mo\"\n").unwrap();
        let mut argv = vec!["crewdeck", "--config", file.to_str().unwrap()];
        argv.extend_from_slice(args);
        let (mut out, mut err) = (Vec::new(), Vec::new());
        let code = run(argv, 1000, &mut out, &mut err);
        (
            code,
            String::from_utf8(out).unwrap(),
            String::from_utf8(err).unwrap(),
        )
    }

    #[test]
    fn status_json_without_mole_is_backend_unavailable() {
        let (code, out, _) = go_without_mole(&["status", "--json"]);
        assert_eq!(code, 5);
        assert_eq!(error_kind(&out), "backend_unavailable");
    }

    #[test]
    fn root_is_refused_before_any_subcommand() {
        for args in [
            &["status", "--json"][..],
            &["core", "update", "--json"],
            &["doctor", "--json"],
            &["mcp", "--json"],
        ] {
            let (code, out, _) = go(0, args);
            assert_eq!(code, 2);
            assert_eq!(error_kind(&out), "run_as_root");
        }
    }

    fn envelope(out: &str, kind: &str) -> serde_json::Value {
        let v: serde_json::Value = serde_json::from_str(out).unwrap();
        assert_eq!(v["schema_version"], 1, "{out}");
        assert_eq!(v["kind"], kind, "{out}");
        v
    }

    #[test]
    fn core_status_json_without_packages_exits_0() {
        let (code, out, _) = go(1000, &["core", "status", "--json", "--offline"]);
        assert_eq!(code, 0, "{out}");
        let v = envelope(&out, "core_status");
        assert!(v["data"]["installed"].is_null(), "{out}");
        assert_eq!(v["data"]["available"]["checked"], false);
    }

    #[test]
    fn doctor_json_without_mole_reports_error_with_exit_9() {
        let (code, out, _) = go_without_mole(&["doctor", "--json"]);
        let v = envelope(&out, "doctor");
        let checks = v["data"]["checks"].as_array().unwrap();
        let status = |id: &str| checks.iter().find(|c| c["id"] == id).unwrap()["status"].clone();
        assert_eq!(status("config"), "ok", "{out}");
        assert_eq!(status("mole_located"), "error", "{out}");
        assert_eq!(code, 9, "{out}");
    }

    #[test]
    fn core_update_and_rollback_fail_with_contract_errors() {
        let (code, out, _) = go(
            1000,
            &["core", "update", "--from", "/nonexistent/origin", "--json"],
        );
        assert_eq!(code, 7, "{out}");
        assert_eq!(error_kind(&out), "core_source_unavailable");
        let (code, out, _) = go(1000, &["core", "rollback", "--json"]);
        assert_eq!(code, 7, "{out}");
        assert_eq!(error_kind(&out), "core_no_previous");
    }

    #[test]
    fn human_mode_error_goes_to_stderr() {
        let (code, out, err) = go_without_mole(&["status"]);
        assert_eq!((code, out.as_str()), (5, ""));
        assert!(err.starts_with("crewdeck: "));
    }

    #[test]
    fn software_apply_needs_an_id() {
        let (code, out, _) = go(1000, &["software", "--apply", "--json"]);
        assert_eq!(code, 2);
        assert_eq!(error_kind(&out), "usage");
        let (code, _, _) = go(1000, &["software", "app:x"]);
        assert_eq!(code, 2);
    }

    /// Ejecuta `args --json` con un `config.toml` de `profile = "nope"` (inválido).
    fn go_with_invalid_config(tag: &str, args: &[&str]) -> (i32, String) {
        isolate();
        let dir = std::env::temp_dir().join(format!("crewdeck-cli-{}-{tag}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("config.toml");
        std::fs::write(&file, "profile = \"nope\"\n").unwrap();
        let mut argv = vec!["crewdeck", "--config", file.to_str().unwrap()];
        argv.extend_from_slice(args);
        argv.push("--json");
        let (mut out, mut err) = (Vec::new(), Vec::new());
        let code = run(argv, 1000, &mut out, &mut err);
        (code, String::from_utf8(out).unwrap())
    }

    #[test]
    fn invalid_config_is_usage_except_for_doctor() {
        let (code, out) = go_with_invalid_config("status", &["status"]);
        assert_eq!(code, 2);
        assert_eq!(error_kind(&out), "usage");
    }

    #[test]
    fn doctor_reports_invalid_config_with_exit_9() {
        let (code, out) = go_with_invalid_config("doctor", &["doctor"]);
        assert_eq!(code, 9);
        let v: serde_json::Value = serde_json::from_str(&out).unwrap();
        assert_eq!(v["kind"], "doctor");
        // Además de `config`, otras comprobaciones (p. ej. `mole_located`) pueden fallar según
        // la máquina; lo que importa es que `config` esté en error y que el código sea 9.
        assert!(v["data"]["summary"]["error"].as_u64().unwrap() >= 1);
        let checks = v["data"]["checks"].as_array().unwrap();
        let config = checks.iter().find(|c| c["id"] == "config").unwrap();
        assert_eq!(config["status"], "error");
        assert!(config["detail"].as_str().unwrap().contains("profile"));
    }

    #[test]
    fn version_follows_c19() {
        let (code, out, _) = go(1000, &["--version"]);
        assert_eq!(code, 0);
        assert_eq!(
            out,
            format!(
                "crewdeck {} (schema 1)\nMole: no instalado (crewdeck core update)\n",
                env!("CARGO_PKG_VERSION")
            )
        );
    }

    #[test]
    fn missing_subcommand_and_unknown_flag_are_usage() {
        assert_eq!(go(1000, &[]).0, 2);
        assert_eq!(go(1000, &["status", "--nope"]).0, 2);
    }

    #[test]
    fn doctor_human_render_has_one_line_per_check_and_hints() {
        let r = DoctorReport::from_checks(vec![
            Check {
                id: "config".into(),
                status: CheckStatus::Ok,
                detail: Some("válido".into()),
                hint: None,
            },
            Check {
                id: "nosudo_shim".into(),
                status: CheckStatus::Error,
                detail: None,
                hint: Some("crewdeck core update --reinstall".into()),
            },
        ]);
        let text = render_doctor(&r);
        assert!(text.contains("OK      config"));
        assert!(text.contains("ERROR   nosudo_shim"));
        assert!(text.ends_with("nosudo_shim: crewdeck core update --reinstall"));
        assert_eq!(doctor::exit_code(&r), 9);
    }

    /// `filetypes coverage`: `--exclude` repetible y exclusiones por defecto siempre dichas.
    #[test]
    fn filetypes_coverage_reports_exclusions_with_reason() {
        let dir = std::env::temp_dir().join(format!("crewdeck-cli-cov-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        for (rel, len) in [("a/x.png", 7), ("a/mystery", 3), ("skip/y.zzz9", 100)] {
            let p = dir.join(rel);
            std::fs::create_dir_all(p.parent().unwrap()).unwrap();
            std::fs::write(p, vec![0u8; len]).unwrap();
        }
        let d = dir.to_str().unwrap();
        let skip = format!("{d}/skip/**");
        let (code, out, _) = go(
            1000,
            &[
                "filetypes",
                "coverage",
                d,
                "--exclude",
                &skip,
                "--no-default-excludes",
            ],
        );
        assert_eq!(code, 0, "{out}");
        let lines: Vec<&str> = out.lines().collect();
        assert_eq!(lines[0], "7 de 10 bytes clasificados");
        assert_eq!(lines[1], "3\t(sin extensión)");
        assert_eq!(lines[2], "# excluidos del total: 100 bytes en 1 ficheros");
        assert_eq!(
            lines[3],
            format!("# excluido\t100\t1 ficheros\t{skip}\tindicado con --exclude")
        );
        // Sin flags: mismo formato de siempre y, como el directorio no es una caché conocida,
        // ninguna exclusión.
        let (code, out, _) = go(1000, &["filetypes", "coverage", d]);
        assert_eq!(code, 0);
        assert_eq!(out.lines().next(), Some("7 de 110 bytes clasificados"));
        assert!(!out.contains("# excluid"), "{out}");
        // Patrón inválido: uso (2).
        let (code, _, _) = go(1000, &["filetypes", "coverage", d, "--exclude", "relativo"]);
        assert_eq!(code, 2);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
