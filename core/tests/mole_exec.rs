//! Ejecución de `mo` (R5) con un `mo` falso: entorno de P-08, validación de la salida, tiempos
//! máximos, modo humano, resolución de C-20 y el `sudo` falso. Nada toca `~/.local/share` ni la
//! red; el árbol real de Mole se prueba aparte (bloque no root de la sección 4 del plan).

use crewdeck_core::backend::mole::{self, MoSource, MoleBackend};
use crewdeck_core::backend::{human_software_apply, nosudo, Backend, Cmd};
use crewdeck_core::contract::*;
use crewdeck_core::error::Error;
use std::ffi::OsString;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

struct Tmp(PathBuf);

impl Tmp {
    fn new(tag: &str) -> Tmp {
        let p = std::env::temp_dir().join(format!("crewdeck-r5-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        std::fs::create_dir_all(&p).unwrap();
        Tmp(p)
    }
}

impl Drop for Tmp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn write_exec(path: &Path, body: &str) {
    std::fs::write(path, body).unwrap();
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).unwrap();
}

struct Case {
    args: &'static str,
    stdout: String,
    stderr: &'static str,
    code: i32,
}

fn case(args: &'static str, stdout: &str) -> Case {
    Case {
        args,
        stdout: stdout.to_string(),
        stderr: "",
        code: 0,
    }
}

/// `mo` falso en `<dir>/mo`: anota argumentos y entorno en `<dir>/log` y responde por `"$*"`.
fn fake_mo(dir: &Path, cases: &[Case]) -> PathBuf {
    let mut script = String::from(
        "#!/bin/sh\nd=$(dirname \"$0\")\n{ printf 'ARGS:'; for a in \"$@\"; do printf ' [%s]' \"$a\"; done; echo; echo \"PATH:$PATH\"; echo \"NOSUDO:$MOLE_NO_SUDO\"; echo \"OPLOG:$MO_NO_OPLOG\"; } >> \"$d/log\"\ncase \"$*\" in\n",
    );
    for (n, c) in cases.iter().enumerate() {
        std::fs::write(dir.join(format!("out{n}")), &c.stdout).unwrap();
        std::fs::write(dir.join(format!("err{n}")), c.stderr).unwrap();
        script += &format!(
            "'{}') cat \"$d/out{n}\"; cat \"$d/err{n}\" >&2; exit {};;\n",
            c.args, c.code
        );
    }
    script += "*) echo \"mo falso: argumentos inesperados: $*\" >&2; exit 99;;\nesac\n";
    let mo = dir.join("mo");
    write_exec(&mo, &script);
    mo
}

fn log(dir: &Path) -> String {
    std::fs::read_to_string(dir.join("log")).unwrap_or_default()
}

fn backend(t: &Tmp, cases: &[Case]) -> MoleBackend {
    let shim = nosudo::ensure(&t.0).unwrap();
    MoleBackend::with_mo(fake_mo(&t.0, cases), shim)
}

const STATUS: &str = r#"{"host":"h","platform":"debian 12","uptime_seconds":9,
  "cpu":{"usage":1.5,"logical_cpu":2},"memory":{"total":10,"used":5}}"#;
const LIST: &str = r#"[
  {"name":"GrafX2","uninstall_name":"com.chez.GrafX2","source":"Flatpak","kind":"flatpak","size_kb":100},
  {"name":"XTerm","uninstall_name":"xterm","source":"apt","kind":"apt","size_kb":200}]"#;

fn report(command: &str, mode: &str) -> String {
    format!(
        r#"{{"emitter_version":1,"command":"{command}","os":"linux","mode":"{mode}","complete":true,"total_bytes":7,
        "items":[{{"id":"a","label":"A","bytes":7,"count":1,"needs_privileges":false,"status":"pending","detail":null}}]}}"#
    )
}

fn kind_of<T: std::fmt::Debug>(r: Result<T, Error>) -> (&'static str, String) {
    let e = r.expect_err("se esperaba un error");
    (e.kind(), e.to_string())
}

// ---------------------------------------------------------------------------------------------
// C-20

#[test]
fn locate_follows_c20_order_and_first_defined_source_wins() {
    let t = Tmp::new("locate");
    let datos = t.0.join("datos");
    let current = datos.join("current");
    std::fs::create_dir_all(&current).unwrap();
    let (env_mo, cfg_mo) = (t.0.join("env-mo"), t.0.join("cfg-mo"));
    for f in [&env_mo, &cfg_mo, &current.join("mo")] {
        write_exec(f, "#!/bin/sh\n");
    }
    let loc = |env: Option<&Path>, cfg: Option<&Path>, datos: Option<&Path>| {
        mole::locate_with(env.map(|p| p.as_os_str().to_owned()), cfg, datos)
    };
    let got = loc(Some(&env_mo), Some(&cfg_mo), Some(&datos)).unwrap();
    assert_eq!(
        (got.path.as_path(), got.source),
        (env_mo.as_path(), MoSource::Env)
    );
    let got = loc(None, Some(&cfg_mo), Some(&datos)).unwrap();
    assert_eq!(
        (got.path.as_path(), got.source),
        (cfg_mo.as_path(), MoSource::Config)
    );
    let got = loc(None, None, Some(&datos)).unwrap();
    assert_eq!(got.source, MoSource::Current);
    assert_eq!(got.path, current.join("mo"));
    // Una variable vacía no cuenta como definida.
    let empty = Some(OsString::new());
    assert_eq!(
        mole::locate_with(empty, Some(&cfg_mo), None)
            .unwrap()
            .source,
        MoSource::Config
    );
}

#[test]
fn locate_errors_are_backend_unavailable_and_do_not_fall_through() {
    let t = Tmp::new("locate-err");
    let good = t.0.join("mo");
    write_exec(&good, "#!/bin/sh\n");
    let missing = t.0.join("nope");
    // CREWDECK_MOLE roto no salta a un `mole_path` válido.
    let (kind, msg) = kind_of(mole::locate_with(
        Some(missing.clone().into_os_string()),
        Some(&good),
        None,
    ));
    assert_eq!(kind, "backend_unavailable");
    assert!(msg.contains("CREWDECK_MOLE") && msg.contains("nope"));
    let (_, msg) = kind_of(mole::locate_with(None, Some(&missing), None));
    assert!(msg.contains("mole_path"));
    let (kind, msg) = kind_of(mole::locate_with(None, None, Some(&t.0)));
    assert_eq!(kind, "backend_unavailable");
    assert!(msg.contains("crewdeck core update"));
    assert_eq!(
        kind_of(mole::locate_with(None, None, None)).0,
        "backend_unavailable"
    );
    // Un directorio no es un `mo`.
    assert_eq!(
        kind_of(mole::locate_with(None, Some(&t.0), None)).0,
        "backend_unavailable"
    );
    assert_eq!(Error::BackendUnavailable(String::new()).exit_code(), 5);
}

// ---------------------------------------------------------------------------------------------
// P-08: entorno y `sudo` falso

#[test]
fn nosudo_ensure_writes_repairs_and_is_idempotent() {
    let t = Tmp::new("nosudo");
    let dir = nosudo::ensure(&t.0).unwrap();
    assert_eq!(dir, t.0.join("libexec/nosudo"));
    let sudo = dir.join("sudo");
    assert_eq!(std::fs::read_to_string(&sudo).unwrap(), nosudo::SHIM);
    assert!(nosudo::SHIM.contains("printf") && !nosudo::SHIM.contains("echo"));
    assert_eq!(
        std::fs::metadata(&sudo).unwrap().permissions().mode() & 0o777,
        0o755
    );
    assert!(nosudo::is_intact(&t.0));

    use std::os::unix::fs::MetadataExt;
    let ino = std::fs::metadata(&sudo).unwrap().ino();
    nosudo::ensure(&t.0).unwrap();
    assert_eq!(
        std::fs::metadata(&sudo).unwrap().ino(),
        ino,
        "no reescribe si ya está bien"
    );

    // Contenido cambiado, sin bit de ejecución, borrado, enlace simbólico: todo se repara.
    std::fs::write(&sudo, "#!/bin/sh\nexec /usr/bin/sudo \"$@\"\n").unwrap();
    assert!(!nosudo::is_intact(&t.0));
    nosudo::ensure(&t.0).unwrap();
    assert!(nosudo::is_intact(&t.0));
    std::fs::set_permissions(&sudo, std::fs::Permissions::from_mode(0o644)).unwrap();
    assert!(!nosudo::is_intact(&t.0));
    nosudo::ensure(&t.0).unwrap();
    assert!(nosudo::is_intact(&t.0));
    std::fs::remove_file(&sudo).unwrap();
    nosudo::ensure(&t.0).unwrap();
    assert!(nosudo::is_intact(&t.0));
    std::fs::remove_file(&sudo).unwrap();
    std::os::unix::fs::symlink("/usr/bin/true", &sudo).unwrap();
    assert!(!nosudo::is_intact(&t.0));
    nosudo::ensure(&t.0).unwrap();
    assert!(nosudo::is_intact(&t.0));
    assert!(!std::fs::symlink_metadata(&sudo)
        .unwrap()
        .file_type()
        .is_symlink());
    // No quedan temporales.
    let names: Vec<_> = std::fs::read_dir(&dir)
        .unwrap()
        .map(|e| e.unwrap().file_name())
        .collect();
    assert_eq!(names, ["sudo"]);
}

#[test]
fn mole_command_puts_the_shim_first_and_sets_p08_env() {
    let t = Tmp::new("env");
    let shim = nosudo::ensure(&t.0).unwrap();
    // `mo` que intenta escalar y vuelca su entorno.
    let mo = t.0.join("mo");
    write_exec(
        &mo,
        "#!/bin/sh\nd=$(dirname \"$0\")\nsudo -n true 2>\"$d/sudo.err\"; echo $? > \"$d/sudo.code\"\nprintf '%s|%s|%s\\n' \"$PATH\" \"$MOLE_NO_SUDO\" \"$MO_NO_OPLOG\"\n",
    );
    let cap = mole::run_captured(mole::mole_command(&mo, &shim), Duration::from_secs(20)).unwrap();
    let out = String::from_utf8(cap.stdout).unwrap();
    let (path, nosudo_var, oplog) = {
        let mut p = out.trim().split('|');
        (p.next().unwrap(), p.next().unwrap(), p.next().unwrap())
    };
    assert!(path.starts_with(&format!("{}:", shim.display())), "{path}");
    assert_eq!((nosudo_var, oplog), ("1", "1"));
    assert_eq!(
        std::fs::read_to_string(t.0.join("sudo.code"))
            .unwrap()
            .trim(),
        "1"
    );
    assert_eq!(
        std::fs::read_to_string(t.0.join("sudo.err"))
            .unwrap()
            .trim(),
        "crewdeck: sudo bloqueado"
    );
}

// ---------------------------------------------------------------------------------------------
// run_captured

#[test]
fn run_captured_reads_more_output_than_a_pipe_holds() {
    let t = Tmp::new("big");
    let mo = t.0.join("mo");
    write_exec(&mo, "#!/bin/sh\nhead -c 700000 /dev/zero | tr '\\0' a\nhead -c 300000 /dev/zero | tr '\\0' b >&2\n");
    let cap = mole::run_captured(mole::mole_command(&mo, &t.0), Duration::from_secs(30)).unwrap();
    assert_eq!((cap.stdout.len(), cap.stderr.len()), (700_000, 300_000));
    assert!(cap.status.success());
}

#[test]
fn run_captured_kills_the_whole_process_group_on_timeout() {
    let t = Tmp::new("timeout");
    let mo = t.0.join("mo");
    // Un nieto que escribiría `alive` si sobreviviera.
    write_exec(
        &mo,
        "#!/bin/sh\nd=$(dirname \"$0\")\n(sleep 2; echo alive > \"$d/alive\") &\nsleep 60\n",
    );
    let t0 = Instant::now();
    let (kind, msg) = kind_of(mole::run_captured(
        mole::mole_command(&mo, &t.0),
        Duration::from_secs(1),
    ));
    assert_eq!(kind, "backend_failed");
    assert!(
        msg.contains("agotó el tiempo (1 s)") && msg.contains("mo"),
        "{msg}"
    );
    assert!(t0.elapsed() < Duration::from_secs(10));
    std::thread::sleep(Duration::from_secs(3));
    assert!(
        !t.0.join("alive").exists(),
        "el nieto sobrevivió al tiempo agotado"
    );
}

#[test]
fn timeouts_follow_p04_with_the_documented_change_for_clean() {
    assert_eq!(mole::TIMEOUT_STATUS.as_secs(), 30);
    assert_eq!(mole::TIMEOUT_ANALYZE.as_secs(), 600);
    assert_eq!(mole::TIMEOUT_OPTIMIZE.as_secs(), 600);
    assert_eq!(mole::TIMEOUT_UNINSTALL_LIST.as_secs(), 120);
    assert_eq!(mole::TIMEOUT_CLEAN.as_secs(), 1200);
}

// ---------------------------------------------------------------------------------------------
// API pública para R21: un `mo` cualquiera, no solo `current`

#[test]
fn status_json_and_analyze_json_run_any_mo_outside_current() {
    let t = Tmp::new("api");
    let elsewhere = t.0.join("otro-sitio");
    std::fs::create_dir_all(&elsewhere).unwrap();
    let shim = nosudo::ensure(&t.0).unwrap();
    let analyze = r#"{"scan_status":"complete","path":"/data","overview":false,"total_size":3,"total_files":3,
        "entries":[{"scan_status":"complete","name":"a.txt","path":"/data/a.txt","size":3,"is_dir":false}],"large_files":[]}"#;
    let mo = fake_mo(
        &elsewhere,
        &[
            case("status --json", STATUS),
            case("analyze --json /data", analyze),
            case("analyze --json ./-weird", analyze),
        ],
    );
    let s = mole::status_json(&mo, &shim).unwrap();
    assert_eq!((s.host.as_str(), s.uptime_seconds), ("h", 9));
    let a = mole::analyze_json(&mo, &shim, Path::new("/data")).unwrap();
    assert_eq!(
        (
            a.total_bytes,
            a.entries.len(),
            a.entries[0].kind.extension.as_deref()
        ),
        (3, 1, Some("txt"))
    );
    // Una ruta que empieza por `-` no se interpreta como opción.
    mole::analyze_json(&mo, &shim, Path::new("-weird")).unwrap();
    let l = log(&elsewhere);
    assert!(l.contains("ARGS: [status] [--json]"));
    assert!(l.contains("ARGS: [analyze] [--json] [/data]"));
    assert!(l.contains("ARGS: [analyze] [--json] [./-weird]"));
    assert!(l.contains(&format!("PATH:{}:", shim.display())));
    assert!(l.contains("NOSUDO:1") && l.contains("OPLOG:1"));
}

#[test]
fn mole_output_is_validated_not_just_the_exit_code() {
    let t = Tmp::new("validate");
    let shim = nosudo::ensure(&t.0).unwrap();
    // Sale 0 y vacío: falta un fichero de `lib/`.
    let mo = fake_mo(&t.0, &[case("status --json", "")]);
    let (kind, msg) = kind_of(mole::status_json(&mo, &shim));
    assert_eq!(kind, "backend_failed");
    assert!(msg.contains("sin salida"), "{msg}");
    // Sale 0 con basura.
    let mo = fake_mo(&t.0, &[case("status --json", "Error: lib missing\n")]);
    assert_eq!(kind_of(mole::status_json(&mo, &shim)).0, "backend_failed");
    // JSON bien formado pero sin las claves obligatorias.
    let mo = fake_mo(&t.0, &[case("status --json", "{}")]);
    assert_eq!(kind_of(mole::status_json(&mo, &shim)).0, "backend_failed");
    // Código distinto de 0: el mensaje lleva el código y el final de stderr.
    let mo = fake_mo(
        &t.0,
        &[Case {
            args: "status --json",
            stdout: STATUS.to_string(),
            stderr: "boom: no disk",
            code: 3,
        }],
    );
    let (kind, msg) = kind_of(mole::status_json(&mo, &shim));
    assert_eq!(kind, "backend_failed");
    assert!(
        msg.contains("código 3") && msg.contains("boom: no disk"),
        "{msg}"
    );
    // No existe el ejecutable.
    let (kind, msg) = kind_of(mole::status_json(&t.0.join("ghost"), &shim));
    assert_eq!(kind, "backend_failed");
    assert!(msg.contains("no se pudo ejecutar"), "{msg}");
}

// ---------------------------------------------------------------------------------------------
// MoleBackend

#[test]
fn clean_and_optimize_use_dry_run_by_default_and_map_the_emitter() {
    let t = Tmp::new("actions");
    let b = backend(
        &t,
        &[
            case("clean --dry-run --json", &report("clean", "preview")),
            case("clean --json", &report("clean", "applied")),
            case("optimize --dry-run --json", &report("optimize", "preview")),
            Case {
                // `optimize` sale 1 si una tarea falló y aun así imprime el informe.
                code: 1,
                ..case("optimize --json", &report("optimize", "applied"))
            },
        ],
    );
    let r = b.clean(false).unwrap();
    assert_eq!(
        (r.mode(), r.total_bytes(), r.items().len()),
        (Mode::Preview, Some(7), 1)
    );
    assert_eq!(b.clean(true).unwrap().mode(), Mode::Applied);
    assert_eq!(b.optimize(false).unwrap().mode(), Mode::Preview);
    assert_eq!(b.optimize(true).unwrap().mode(), Mode::Applied);
    let l = log(&t.0);
    assert!(!l.contains("[-y]") && !l.contains("--noconfirm"), "{l}");
}

#[test]
fn old_mole_without_the_json_emitter_is_unsupported_on_platform() {
    let t = Tmp::new("old");
    for (cmd, err) in [
        ("clean", "Unknown option: --json"),
        ("optimize", "Unknown option for mo optimize: --json"),
    ] {
        let b = backend(
            &t,
            &[Case {
                args: if cmd == "clean" {
                    "clean --dry-run --json"
                } else {
                    "optimize --dry-run --json"
                },
                stdout: String::new(),
                stderr: err,
                code: 1,
            }],
        );
        let r = if cmd == "clean" {
            b.clean(false)
        } else {
            b.optimize(false)
        };
        let (kind, msg) = kind_of(r);
        assert_eq!(kind, "unsupported_on_platform");
        assert!(msg.contains("crewdeck core update"), "{msg}");
        assert_eq!(Error::UnsupportedOnPlatform(String::new()).exit_code(), 4);
    }
}

#[test]
fn clean_fails_on_empty_output_wrong_report_and_exit_without_report() {
    let t = Tmp::new("clean-bad");
    let b = backend(&t, &[case("clean --dry-run --json", "")]);
    assert_eq!(kind_of(b.clean(false)).0, "backend_failed");
    // Pidió vista previa y llegó un informe aplicado.
    let b = backend(
        &t,
        &[case("clean --dry-run --json", &report("clean", "applied"))],
    );
    assert_eq!(kind_of(b.clean(false)).0, "backend_failed");
    let b = backend(
        &t,
        &[Case {
            args: "clean --dry-run --json",
            stdout: String::new(),
            stderr: "Mole no puede ejecutarse como root",
            code: 1,
        }],
    );
    let (kind, msg) = kind_of(b.clean(false));
    assert_eq!(kind, "backend_failed");
    assert!(msg.contains("como root"), "{msg}");
}

#[test]
fn software_preview_lists_and_apply_needs_ids_from_the_list() {
    let t = Tmp::new("sw");
    let b = backend(&t, &[case("uninstall --list", LIST)]).with_os(Some(Os::Linux));
    let r = b.software(false, &[]).unwrap();
    assert_eq!(
        (r.mode(), r.items().len(), r.total_bytes()),
        (Mode::Preview, 2, Some(300 * 1024))
    );
    // Un id que no está en la lista no llega a Mole.
    let (kind, msg) = kind_of(b.software(true, &["app:nope".to_string()]));
    assert_eq!(kind, "usage");
    assert!(msg.contains("app:nope"));
    assert!(!log(&t.0).contains("--yes"));
}

#[test]
fn software_apply_on_linux_runs_uninstall_yes_and_reads_the_summary() {
    let t = Tmp::new("sw-apply");
    let summary = "\n⚙ apt removes xterm\n◎ Needs admin access, not removed: xterm\nUninstall complete\nRemoved: GrafX2\nNot removed: 1 app\n";
    let b = backend(
        &t,
        &[
            case("uninstall --list", LIST),
            // Mole sale 0 con una mezcla.
            case("uninstall --yes com.chez.GrafX2 xterm", summary),
        ],
    )
    .with_os(Some(Os::Linux));
    let ids = ["app:com.chez.GrafX2", "app:xterm", "app:xterm"].map(String::from);
    let r = b.software(true, &ids).unwrap();
    let st: Vec<_> = r
        .items()
        .iter()
        .map(|i| (i.id.as_str(), i.status))
        .collect();
    assert_eq!(
        st,
        [
            ("app:com.chez.GrafX2", ItemStatus::Done),
            ("app:xterm", ItemStatus::Skipped)
        ]
    );
    assert_eq!(r.exit_code(), 0);
    assert!(log(&t.0).contains("ARGS: [uninstall] [--yes] [com.chez.GrafX2] [xterm]"));
    assert!(!log(&t.0).contains("[-y]"));
}

#[test]
fn software_apply_exit_1_with_everything_needing_root_gives_exit_3() {
    let t = Tmp::new("sw-root");
    let b = backend(
        &t,
        &[
            case("uninstall --list", LIST),
            Case {
                code: 1,
                ..case(
                    "uninstall --yes xterm",
                    "◎ Needs admin access, not removed: xterm\nNothing was removed\nNot removed: 1 app\n",
                )
            },
        ],
    )
    .with_os(Some(Os::Linux));
    let r = b.software(true, &["app:xterm".to_string()]).unwrap();
    assert_eq!(r.exit_code(), 3);
    // Código 1 sin el resumen de Mole: no hay informe que dar.
    let b = backend(
        &t,
        &[
            case("uninstall --list", LIST),
            Case {
                code: 1,
                stderr: "Run mo uninstall in a terminal, or name the apps: mo uninstall <name>.",
                ..case("uninstall --yes xterm", "")
            },
        ],
    )
    .with_os(Some(Os::Linux));
    let (kind, msg) = kind_of(b.software(true, &["app:xterm".to_string()]));
    assert_eq!(kind, "backend_failed");
    assert!(msg.contains("in a terminal"), "{msg}");
}

#[test]
fn software_apply_does_not_exist_on_macos_and_never_runs_mo() {
    let t = Tmp::new("sw-mac");
    let b = backend(&t, &[case("uninstall --list", LIST)]).with_os(Some(Os::Macos));
    let (kind, msg) = kind_of(b.software(true, &["app:xterm".to_string()]));
    assert_eq!(kind, "unsupported_on_platform");
    assert!(
        msg.contains("macOS") && msg.contains("software --apply"),
        "{msg}"
    );
    assert_eq!(log(&t.0), "", "no debe ejecutar mo");
    // La vista previa sí funciona en macOS.
    assert_eq!(b.software(false, &[]).unwrap().items().len(), 2);
}

#[test]
fn human_software_apply_is_unsupported_on_macos_and_never_runs_mo() {
    let t = Tmp::new("sw-human-mac");
    let b = backend(&t, &[case("uninstall --list", LIST)]).with_os(Some(Os::Macos));
    let mut out = Vec::new();
    let r = human_software_apply(&b, &["app:xterm".to_string()], &mut out);
    let (kind, _) = kind_of(r);
    assert_eq!(kind, "unsupported_on_platform");
    assert_eq!(log(&t.0), "", "no debe abrir la TUI ni ejecutar mo");
}

#[test]
fn human_software_apply_on_linux_respects_the_ids_and_does_not_open_the_tui() {
    let t = Tmp::new("sw-human-linux");
    let summary = "Uninstall complete\nRemoved: XTerm\n";
    let b = backend(
        &t,
        &[
            case("uninstall --list", LIST),
            case("uninstall --yes xterm", summary),
        ],
    )
    .with_os(Some(Os::Linux));
    let mut out = Vec::new();
    let code = human_software_apply(&b, &["app:xterm".to_string()], &mut out).unwrap();
    assert_eq!(code, 0);
    let text = String::from_utf8(out).unwrap();
    assert!(
        text.contains("app:xterm") && text.contains("done"),
        "{text}"
    );
    let l = log(&t.0);
    assert!(l.contains("ARGS: [uninstall] [--yes] [xterm]"), "{l}");
    assert!(
        !l.contains("ARGS: [uninstall]\n"),
        "no debe abrir la TUI: {l}"
    );
    // Un id desconocido no llega a Mole.
    let (kind, _) = kind_of(human_software_apply(
        &b,
        &["app:nope".to_string()],
        &mut Vec::new(),
    ));
    assert_eq!(kind, "usage");
}

#[test]
fn status_and_analyze_through_the_backend_trait() {
    let t = Tmp::new("trait");
    let b = backend(
        &t,
        &[
            case("status --json", STATUS),
            case(
                "analyze --json /x",
                r#"{"scan_status":"complete","path":"/x","overview":false,"total_size":0,"total_files":0,"entries":[],"large_files":[]}"#,
            ),
        ],
    );
    assert_eq!(b.kind(), BackendKind::Mole);
    assert_eq!(b.status().unwrap().host, "h");
    assert_eq!(b.analyze(Path::new("/x")).unwrap().path, "/x");
}

// ---------------------------------------------------------------------------------------------
// Modo humano

#[test]
fn human_mode_args_default_to_preview() {
    let h = |c, apply, p: Option<&Path>| -> Vec<String> {
        mole::human_args(c, apply, p)
            .iter()
            .map(|a| a.to_string_lossy().into_owned())
            .collect()
    };
    assert_eq!(h(Cmd::Clean, false, None), ["clean", "--dry-run"]);
    assert_eq!(h(Cmd::Clean, true, None), ["clean"]);
    assert_eq!(h(Cmd::Optimize, false, None), ["optimize", "--dry-run"]);
    assert_eq!(h(Cmd::Optimize, true, None), ["optimize"]);
    assert_eq!(h(Cmd::Status, false, None), ["status"]);
    assert_eq!(h(Cmd::Software, false, None), ["uninstall"]);
    assert_eq!(h(Cmd::Software, true, None), ["uninstall"]);
    assert_eq!(
        h(Cmd::Analyze, false, Some(Path::new("/home/u"))),
        ["analyze", "/home/u"]
    );
    assert_eq!(h(Cmd::Analyze, false, None), ["analyze"]);
    assert_eq!(
        h(Cmd::Analyze, false, Some(Path::new("-x"))),
        ["analyze", "./-x"]
    );
}

/// El hijo es este mismo binario de test: `interactive` hace `exec` y no vuelve, así que solo se
/// puede probar desde otro proceso.
#[test]
fn interactive_replaces_the_process_with_mo_and_keeps_its_exit_code() {
    const KEY: &str = "CREWDECK_R5_EXEC_DIR";
    if let Some(dir) = std::env::var_os(KEY) {
        let dir = PathBuf::from(dir);
        let b = MoleBackend::with_mo(dir.join("mo"), dir.join("shim"));
        let e = b.interactive(Cmd::Clean, false, None);
        panic!("exec no debía volver: {e:?}");
    }
    let t = Tmp::new("exec");
    write_exec(
        &t.0.join("mo"),
        "#!/bin/sh\nd=$(dirname \"$0\")\n{ echo \"ARGS: $*\"; echo \"PATH:$PATH\"; echo \"NOSUDO:$MOLE_NO_SUDO\"; echo \"OPLOG:$MO_NO_OPLOG\"; } > \"$d/log\"\nexit 7\n",
    );
    let me = std::env::current_exe().unwrap();
    let status = std::process::Command::new(me)
        .args([
            "interactive_replaces_the_process_with_mo_and_keeps_its_exit_code",
            "--exact",
            "--nocapture",
        ])
        .env(KEY, &t.0)
        .stdout(std::process::Stdio::null())
        .status()
        .unwrap();
    assert_eq!(status.code(), Some(7));
    let l = log(&t.0);
    assert!(l.contains("ARGS: clean --dry-run"), "{l}");
    assert!(l.contains(&format!("PATH:{}/shim:", t.0.display())), "{l}");
    assert!(l.contains("NOSUDO:1") && l.contains("OPLOG:1"), "{l}");
}

fn pid_alive(pid: i32) -> bool {
    // SAFETY: la señal 0 solo comprueba si el proceso existe.
    unsafe { libc::kill(pid, 0) == 0 }
}

/// Un `mo` que duerme 30 s: al recibir `sig` el proceso que lo ejecuta debe matar su grupo en
/// menos de 2 s y salir con 128+sig. El proceso es este binario de test (como `interactive`).
fn cancel_kills_mo_group(test: &str, sig: i32) {
    const KEY: &str = "CREWDECK_C2_CANCEL_DIR";
    if let Some(dir) = std::env::var_os(KEY) {
        let dir = PathBuf::from(dir);
        let b = MoleBackend::with_mo(dir.join("mo"), dir.join("shim"));
        let _ = b.status();
        panic!("la cancelación debía salir del proceso");
    }
    let t = Tmp::new(test);
    write_exec(
        &t.0.join("mo"),
        "#!/bin/sh\nd=$(dirname \"$0\")\nsleep 30 &\necho \"$$ $(ps -o pgid= -p $$ | tr -d ' ') $!\" > \"$d/pids.tmp\"\nmv \"$d/pids.tmp\" \"$d/pids\"\nwait\n",
    );
    let me = std::env::current_exe().unwrap();
    let mut child = std::process::Command::new(me)
        .args([test, "--exact", "--nocapture"])
        .env(KEY, &t.0)
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .unwrap();
    let start = Instant::now();
    let pids = loop {
        if let Ok(s) = std::fs::read_to_string(t.0.join("pids")) {
            break s;
        }
        assert!(start.elapsed() < Duration::from_secs(10), "mo no arrancó");
        std::thread::sleep(Duration::from_millis(20));
    };
    let ids: Vec<i32> = pids
        .split_whitespace()
        .map(|n| n.parse().unwrap())
        .collect();
    let (mo_pid, mo_group, sleeper) = (ids[0], ids[1], ids[2]);
    assert_eq!(mo_pid, mo_group, "mo debe ser líder de su grupo");
    let sent = Instant::now();
    // SAFETY: manda la señal al proceso que acabamos de lanzar.
    unsafe { libc::kill(child.id() as i32, sig) };
    let status = child.wait().unwrap();
    while (pid_alive(mo_pid) || pid_alive(sleeper)) && sent.elapsed() < Duration::from_secs(2) {
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(!pid_alive(mo_pid), "mo sigue vivo");
    assert!(!pid_alive(sleeper), "el nieto de mo sigue vivo");
    assert!(
        sent.elapsed() < Duration::from_secs(2),
        "tardó {:?}",
        sent.elapsed()
    );
    assert_eq!(status.code(), Some(128 + sig));
}

#[test]
fn sigterm_kills_the_mo_group_and_exits_143() {
    cancel_kills_mo_group("sigterm_kills_the_mo_group_and_exits_143", libc::SIGTERM);
}

#[test]
fn sigint_kills_the_mo_group_and_exits_130() {
    cancel_kills_mo_group("sigint_kills_the_mo_group_and_exits_130", libc::SIGINT);
}

// ---------------------------------------------------------------------------------------------
// U4: análisis parcial → lista de carpetas no leídas (el análisis nunca se corta)

fn partial_json(dir: &Path, status: &str) -> String {
    format!(
        r#"{{"scan_status":"{status}","path":"{d}","overview":false,"total_size":10,"total_files":2,
        "entries":[{{"scan_status":"{status}","name":"a","path":"{d}/a","size":10,"is_dir":true}}],"large_files":[]}}"#,
        d = dir.display()
    )
}

#[test]
fn a_partial_analysis_lists_the_folders_it_could_not_read_and_a_complete_one_does_not() {
    let t = Tmp::new("unread");
    let shim = nosudo::ensure(&t.0).unwrap();
    let data = t.0.join("data");
    let locked = data.join("a/locked");
    std::fs::create_dir_all(&locked).unwrap();
    std::fs::create_dir_all(data.join("a/ok/deep")).unwrap();
    let args: &'static str =
        Box::leak(format!("analyze --json {}", data.display()).into_boxed_str());
    let mo_dir = t.0.join("mo");
    std::fs::create_dir_all(&mo_dir).unwrap();
    let mo = fake_mo(&mo_dir, &[case(args, &partial_json(&data, "partial"))]);
    std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o000)).unwrap();
    let a = mole::analyze_json(&mo, &shim, &data).unwrap();
    std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o755)).unwrap();
    assert_eq!(a.scan_status, ScanStatus::Partial);
    // root lee todo y no hay carpeta ilegible que listar.
    if unsafe { libc::geteuid() } != 0 {
        assert_eq!(a.unread.len(), 1, "{:?}", a.unread);
        assert_eq!(a.unread[0].path, locked.display().to_string());
    }
    let mo2_dir = t.0.join("mo2");
    std::fs::create_dir_all(&mo2_dir).unwrap();
    let mo2 = fake_mo(&mo2_dir, &[case(args, &partial_json(&data, "complete"))]);
    assert!(mole::analyze_json(&mo2, &shim, &data)
        .unwrap()
        .unread
        .is_empty());
}
