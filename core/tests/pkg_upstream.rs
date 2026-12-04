//! `core update` desde la release oficial de Mole (`github:tw93/Mole`, U1) contra una API de
//! GitHub falsa en 127.0.0.1: zip del código, `binaries-darwin-<arch>.tar.gz` y `SHA256SUMS`
//! de mentira pero completos (`mo` es un script `sh`), y una serie de parches de prueba que se
//! genera con `diff -u`. La serie y la ruta reales (V1.75.0 de verdad) se prueban a mano; aquí
//! están los casos de fallo.

#[path = "fixtures/pkg/support.rs"]
mod support;

use crewdeck_core::contract::{CoreUpdate, Platform, UpdateResult};
use crewdeck_core::error::Error;
use crewdeck_core::pkg::patches::Series;
use crewdeck_core::pkg::source::{upstream_version, Source};
use crewdeck_core::pkg::upstream::{display_version, update_locked};
use crewdeck_core::pkg::util::sha256_hex;
use crewdeck_core::pkg::{rollback, status, CoreArgs, Env};
use std::io::Write;
use std::path::Path;
use std::process::Command;
use support::*;

// ---------------------------------------------------------------------------------------------
// Árbol de código de mentira

#[derive(Clone, Copy, PartialEq)]
enum Variant {
    /// El código contra el que se escribieron los parches.
    Base,
    /// Cinco líneas más arriba: los parches aplican con desplazamiento.
    Shifted,
    /// Las dos líneas de contexto más lejanas del hunk de 0001 cambiadas: pide fuzz 2.
    Fuzz2,
    /// Lo que rodea al hunk de 0001 ya no se parece en nada.
    Conflict,
}

fn update_sh(v: Variant) -> String {
    let mut lines: Vec<String> = (1..=20).map(|n| format!("l{n:02}")).collect();
    match v {
        Variant::Base => {}
        Variant::Shifted => {
            let mut head: Vec<String> = (1..=5).map(|n| format!("nuevo{n}")).collect();
            head.extend(lines);
            lines = head;
        }
        Variant::Fuzz2 => {
            lines[7] = "l08 cambiada".to_string();
            lines[8] = "l09 cambiada".to_string();
        }
        Variant::Conflict => {
            for l in lines.iter_mut().take(14).skip(5) {
                *l = format!("otra cosa {l}");
            }
        }
    }
    lines.join("\n") + "\n"
}

const CLEAN_OLD: &str = "#!/bin/sh\necho \"Unknown option: --json\" >&2\nexit 2\n";
const CLEAN_NEW: &str = "#!/bin/sh\ncat <<'EOF'\n{\"emitter_version\":1,\"command\":\"clean\",\"os\":\"macos\",\"mode\":\"preview\",\"complete\":true,\"total_bytes\":0,\"items\":[{\"id\":\"system\",\"label\":\"System\",\"bytes\":null,\"count\":null,\"needs_privileges\":true,\"status\":\"skipped\",\"detail\":\"needs_privileges\"}]}\nEOF\n";

fn mo_script() -> String {
    r#"#!/bin/sh
d=$(dirname "$0")
if grep -q strict-home "$d/mole" 2>/dev/null; then
  case "$HOME" in */crewdeck-smoke-*/home) ;; *) echo "HOME real: $HOME" >&2; exit 9 ;; esac
fi
case "$1 $2" in
  "--version "*) printf 'Mole version %s\n' "$(sed -n 's/^VERSION="\(.*\)"/\1/p' "$d/mole")" ;;
  "status --json") cat "$d/lib/status.json" ;;
  "clean --dry-run") shift; exec sh "$d/bin/clean.sh" "$@" ;;
  "analyze --json")
    dir="$3"; sep=""
    printf '{"scan_status":"complete","path":"%s","overview":false,"total_size":6144,"total_files":3,"entries":[' "$dir"
    for f in "$dir"/*; do
      printf '%s{"scan_status":"complete","name":"%s","path":"%s","size":1024,"is_dir":false}' "$sep" "$(basename "$f")" "$f"
      sep=","
    done
    printf '],"large_files":[]}\n' ;;
  *) echo "uso: mo ..." >&2; exit 2 ;;
esac
"#
    .to_string()
}

/// `diff -u` de `old` a `new` con rutas `a/<path>` y `b/<path>`, como un parche de git.
fn make_patch(path: &str, old: &str, new: &str) -> Vec<u8> {
    let t = tmp("diff");
    std::fs::write(t.path().join("old"), old).unwrap();
    std::fs::write(t.path().join("new"), new).unwrap();
    let out = Command::new("diff")
        .current_dir(t.path())
        .args(["-u", "--label", &format!("a/{path}"), "--label"])
        .arg(format!("b/{path}"))
        .args(["old", "new"])
        .output()
        .unwrap();
    assert_eq!(
        out.status.code(),
        Some(1),
        "diff debe encontrar diferencias"
    );
    out.stdout
}

const P1: &str = "0001-no-self-update.patch";
const P2: &str = "0002-json-events.patch";

/// Serie de prueba: 0001 añade la guarda a `lib/manage/update.sh` y 0002 da el JSON a `clean`.
/// Con `json_works = false`, 0002 solo retoca un comentario (el smoke de `clean` fallará).
fn series(max_fuzz: u8, json_works: bool, tested: Option<(&str, &str)>) -> Series {
    let clean_new = if json_works {
        CLEAN_NEW.to_string()
    } else {
        format!("{CLEAN_OLD}# retocado\n")
    };
    series_with_clean(max_fuzz, &clean_new, tested)
}

/// Como `series`, con el contenido que 0002 deja en `bin/clean.sh`.
fn series_with_clean(max_fuzz: u8, clean_new: &str, tested: Option<(&str, &str)>) -> Series {
    let base = update_sh(Variant::Base);
    let mut with: Vec<String> = base.lines().map(str::to_string).collect();
    with.insert(
        10,
        "# Managed by Crewdeck: use crewdeck core update".to_string(),
    );
    let p1 = make_patch("lib/manage/update.sh", &base, &(with.join("\n") + "\n"));
    let p2 = make_patch("bin/clean.sh", CLEAN_OLD, clean_new);
    let tested: Vec<_> = tested
        .iter()
        .map(|(t, c)| serde_json::json!({"tag": t, "commit": c}))
        .collect();
    let json = serde_json::json!({
        "format": 1, "os": "macos", "level": 1, "min_crewdeck": "0.1.0", "max_fuzz": max_fuzz,
        "tested": tested,
        "patches": [
            {"name": P1, "covers": "guarda de mo update", "contract": "test"},
            {"name": P2, "covers": "emisor json", "contract": "test"},
        ]
    })
    .to_string();
    Series::from_json(&json, |n| match n {
        P1 => Some(p1.clone()),
        P2 => Some(p2.clone()),
        _ => None,
    })
    .unwrap()
}

fn code_files(version: &str, v: Variant) -> Vec<(String, Vec<u8>, u32)> {
    code_files_with(version, v, false)
}

/// Con `strict_home`, el `mo` falso se niega (salida 9) si su `HOME` no es el de scratch de la
/// prueba de humo aislada.
fn code_files_with(version: &str, v: Variant, strict_home: bool) -> Vec<(String, Vec<u8>, u32)> {
    let f = |p: &str, c: &str, m: u32| (p.to_string(), c.as_bytes().to_vec(), m);
    let marker = if strict_home { "# strict-home\n" } else { "" };
    vec![
        f(
            "mole",
            &format!("#!/bin/sh\nVERSION=\"{version}\"\n{marker}"),
            0o755,
        ),
        f("mo", &mo_script(), 0o755),
        f("LICENSE", "GPL-3.0 de prueba\n", 0o644),
        f("bin/clean.sh", CLEAN_OLD, 0o755),
        f("bin/analyze.sh", "#!/bin/sh\n", 0o755),
        f("lib/status.json", STATUS, 0o644),
        f("lib/manage/update.sh", &update_sh(v), 0o755),
        f("tests/clean_json.bats", "# tests\n", 0o644),
        // Fuera de lo que se instala: ni se extrae.
        f("docs/README.md", "no se instala\n", 0o644),
        f(".github/workflows/x.yml", "no se instala\n", 0o644),
    ]
}

fn zip_bytes(
    commit: &str,
    files: &[(String, Vec<u8>, u32)],
    extra: impl Fn(&mut zip::ZipWriter<std::io::Cursor<Vec<u8>>>),
) -> Vec<u8> {
    use zip::write::SimpleFileOptions;
    let mut w = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
    w.set_comment(commit.to_string());
    let top = format!("tw93-Mole-{}", &commit[..7]);
    w.add_directory(format!("{top}/"), SimpleFileOptions::default())
        .unwrap();
    for (p, c, m) in files {
        w.start_file(
            format!("{top}/{p}"),
            SimpleFileOptions::default().unix_permissions(*m),
        )
        .unwrap();
        w.write_all(c).unwrap();
    }
    extra(&mut w);
    w.finish().unwrap().into_inner()
}

fn binaries_tgz(sfx: &str) -> Vec<u8> {
    let mut b = tar::Builder::new(Vec::new());
    for n in ["analyze", "status"] {
        let data = format!("binario {n} de prueba\n").into_bytes();
        let mut h = tar::Header::new_gnu();
        h.set_size(data.len() as u64);
        h.set_mode(0o755);
        h.set_cksum();
        b.append_data(&mut h, format!("{n}-darwin-{sfx}"), data.as_slice())
            .unwrap();
    }
    gzip(&b.into_inner().unwrap())
}

// ---------------------------------------------------------------------------------------------
// API de GitHub de mentira

struct Fake {
    tag: String,
    version: String,
    commit: String,
    variant: Variant,
    sfx: String,
    /// Sustituye al `SHA256SUMS` o a las piezas.
    sums: Option<String>,
    zip: Option<Vec<u8>>,
    bins: Option<Vec<u8>>,
    truncate_bins: bool,
    rate_limit: bool,
    strict_home: bool,
}

impl Fake {
    fn new(version: &str, variant: Variant) -> Fake {
        Fake {
            tag: format!("V{version}"),
            version: version.to_string(),
            commit: sha256_hex(version.as_bytes())[..40].to_string(),
            variant,
            sfx: "arm64".to_string(),
            sums: None,
            zip: None,
            bins: None,
            truncate_bins: false,
            rate_limit: false,
            strict_home: false,
        }
    }

    fn serve(&self) -> Server {
        let zip = self.zip.clone().unwrap_or_else(|| {
            zip_bytes(
                &self.commit,
                &code_files_with(&self.version, self.variant, self.strict_home),
                |_| {},
            )
        });
        let bins = self.bins.clone().unwrap_or_else(|| binaries_tgz(&self.sfx));
        let bins_name = format!("binaries-darwin-{}.tar.gz", self.sfx);
        let sums = self.sums.clone().unwrap_or_else(|| {
            format!(
                "{}  {bins_name}\n{}  analyze-darwin-{}\n",
                sha256_hex(&bins),
                sha256_hex(b"suelto"),
                self.sfx
            )
        });
        let list = serde_json::json!([
            {"tag_name": "V9.0.0", "draft": true, "prerelease": false, "assets": []},
            {"tag_name": "V8.0.0", "draft": false, "prerelease": true, "assets": []},
            {"tag_name": "V0.8.0-linux", "draft": false, "prerelease": false, "assets": []},
            {"tag_name": "V7.0.0-windows", "draft": false, "prerelease": false, "assets": []},
            {"tag_name": self.tag, "draft": false, "prerelease": false, "assets": [
                {"id": 11, "name": bins_name},
                {"id": 12, "name": "SHA256SUMS"},
                {"id": 13, "name": format!("analyze-darwin-{}", self.sfx)},
            ]},
        ])
        .to_string()
        .into_bytes();
        let (tag, truncate, rate) = (self.tag.clone(), self.truncate_bins, self.rate_limit);
        Server::start(move |path| {
            if rate {
                return Reply::status(403)
                    .with("x-ratelimit-remaining", "0")
                    .with("x-ratelimit-reset", "1796384908");
            }
            if path.starts_with("/repos/tw93/Mole/releases?") {
                return Reply::ok(list.clone());
            }
            if path == "/repos/tw93/Mole/releases/assets/11" {
                let r = Reply::ok(if truncate {
                    bins[..bins.len() / 2].to_vec()
                } else {
                    bins.clone()
                });
                return if truncate {
                    r.with("X-Declare-Length", &bins.len().to_string())
                } else {
                    r
                };
            }
            if path == "/repos/tw93/Mole/releases/assets/12" {
                return Reply::ok(sums.clone().into_bytes());
            }
            if path == format!("/repos/tw93/Mole/zipball/{tag}") {
                return Reply::ok(zip.clone());
            }
            Reply::status(404)
        })
    }
}

fn macos_env(root: &Path, srv: &Server) -> Env {
    let mut env = env_in(root);
    env.platform = Platform {
        os: "macos".to_string(),
        arch: "aarch64".to_string(),
    };
    env.github_api = Some(srv.url());
    env
}

/// Argumentos sin confirmación de tag no probado (lo que escribe quien no pasa el flag).
fn plain_args() -> CoreArgs {
    CoreArgs {
        from: Some("github:tw93/Mole".to_string()),
        ..CoreArgs::default()
    }
}

/// Los casos instalan tags inventados que no están en la serie de prueba: se confirman como
/// lo haría el usuario con `--allow-untested-tag`.
fn upstream_args_for(tag: &str) -> CoreArgs {
    CoreArgs {
        allow_untested_tag: Some(tag.to_string()),
        ..plain_args()
    }
}

fn upstream_args() -> CoreArgs {
    upstream_args_for("V1.75.0")
}

fn run(env: &Env, series: &Series, args: &CoreArgs) -> Result<CoreUpdate, Error> {
    let src = Source::parse("github:tw93/Mole", "flag").unwrap();
    update_locked(env, &src, args, series)
}

fn link(env: &Env, name: &str) -> Option<String> {
    std::fs::read_link(env.link(name))
        .ok()
        .map(|p| p.to_string_lossy().into_owned())
}

/// Todo lo que cuelga de `<datos>` salvo el bloqueo, para comprobar «no cambia nada».
fn snapshot(env: &Env) -> String {
    let mut names: Vec<String> = std::fs::read_dir(&env.datos)
        .map(|r| {
            r.map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
                .collect()
        })
        .unwrap_or_default();
    names.sort();
    names.retain(|n| ![".core.lock", ".staging", "libexec"].contains(&n.as_str()));
    format!(
        "{names:?} current={:?} previous={:?} staging={}",
        link(env, "current"),
        link(env, "previous"),
        std::fs::read_dir(env.staging())
            .map(|r| r.count())
            .unwrap_or(0)
    )
}

fn expect_err(r: Result<CoreUpdate, Error>) -> Error {
    match r {
        Err(e) => e,
        Ok(u) => panic!("se esperaba un error y se instaló {:?}", u.to.version),
    }
}

fn no_unpatched_code(env: &Env, tree: &str) {
    let dir = env.datos.join(tree);
    let update = std::fs::read_to_string(dir.join("lib/manage/update.sh")).unwrap();
    assert!(update.contains("Managed by Crewdeck"), "árbol sin parchear");
}

// ---------------------------------------------------------------------------------------------
// Casos felices

#[test]
fn clean_install_from_scratch_patches_and_records_everything() {
    let t = tmp("up-clean");
    let fake = Fake::new("1.75.0", Variant::Base);
    let srv = fake.serve();
    let env = macos_env(t.path(), &srv);
    let s = series(1, true, None);

    let u = run(&env, &s, &upstream_args()).unwrap();
    assert_eq!(u.result, UpdateResult::Updated);
    assert!(u.from.is_none());
    assert_eq!(u.to.version, "1.75.0-cd1");
    assert_eq!(display_version(&u.to.version), "1.75.0+cd1");
    assert_eq!(u.to.origin.as_deref(), Some("github:tw93/Mole"));
    assert_eq!(u.signature, "unsigned");
    assert_eq!(u.smoke.clean_json, Some(true));
    assert_eq!(link(&env, "current").as_deref(), Some("mole-1.75.0-cd1"));
    assert_eq!(link(&env, "previous"), None);
    no_unpatched_code(&env, "mole-1.75.0-cd1");

    let tree = env.datos.join("mole-1.75.0-cd1");
    for f in [
        "mo",
        "mole",
        "LICENSE",
        "CREWDECK-NOTICE.md",
        "bin/analyze-go",
        "bin/status-go",
        "bin/clean.sh",
    ] {
        assert!(tree.join(f).is_file(), "falta {f}");
    }
    assert!(!tree.join("tests").exists() && !tree.join("docs").exists());
    let clean = std::fs::read_to_string(tree.join("bin/clean.sh")).unwrap();
    assert!(clean.contains("emitter_version"), "0002 no se aplicó");

    // El manifiesto registra versión, nivel, hash de cada parche y de cada pieza.
    let meta: serde_json::Value =
        serde_json::from_slice(&std::fs::read(tree.join(".crewdeck-manifest.json")).unwrap())
            .unwrap();
    let m = &meta["manifest"];
    assert_eq!(m["mole"]["version"], "1.75.0");
    assert_eq!(m["mole"]["ref"], "V1.75.0");
    assert_eq!(m["mole"]["commit"], fake.commit);
    assert_eq!(m["build_rev"], 1);
    let names: Vec<_> = m["patches"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p["name"].as_str().unwrap())
        .collect();
    assert_eq!(names, [P1, P2]);
    for (p, sp) in m["patches"].as_array().unwrap().iter().zip(&s.patches) {
        assert_eq!(p["sha256"], sp.sha256);
    }
    assert_eq!(m["upstream"]["source"], "github:tw93/Mole");
    assert_eq!(m["upstream"]["patch_level"], 1);
    let assets = m["upstream"]["assets"].as_array().unwrap();
    assert_eq!(assets[0]["name"], "binaries-darwin-arm64.tar.gz");
    assert_eq!(assets[0]["listed"], true);
    assert_eq!(assets[1]["listed"], false);

    // Tres bajadas: lista de releases, SHA256SUMS + binarios y el zip. Nada de `mo update`.
    let paths = srv.paths();
    assert_eq!(paths.iter().filter(|p| p.contains("/releases?")).count(), 1);
    assert!(paths.contains(&"/repos/tw93/Mole/zipball/V1.75.0".to_string()));
    // Un segundo `update` no baja más que la lista.
    let n = srv.paths().len();
    let again = run(&env, &s, &upstream_args()).unwrap();
    assert_eq!(again.result, UpdateResult::AlreadyCurrent);
    assert_eq!(srv.paths().len(), n + 1);
}

#[test]
fn update_to_newer_upstream_with_shifted_patch_and_rollback() {
    let t = tmp("up-newer");
    let old = Fake::new("1.75.0", Variant::Base).serve();
    let s = series(1, true, None);
    run(&macos_env(t.path(), &old), &s, &upstream_args()).unwrap();

    let new = Fake::new("1.76.0", Variant::Shifted).serve();
    let env = macos_env(t.path(), &new);
    let u = run(&env, &s, &upstream_args_for("V1.76.0")).unwrap();
    assert_eq!(u.result, UpdateResult::Updated);
    assert_eq!(u.from.unwrap().version, "1.75.0-cd1");
    assert_eq!(u.to.version, "1.76.0-cd1");
    assert_eq!(link(&env, "current").as_deref(), Some("mole-1.76.0-cd1"));
    assert_eq!(link(&env, "previous").as_deref(), Some("mole-1.75.0-cd1"));
    no_unpatched_code(&env, "mole-1.76.0-cd1");
    // El hunk se desplazó 5 líneas: la guarda quedó en su sitio (tras la l10 desplazada).
    let upd =
        std::fs::read_to_string(env.datos.join("mole-1.76.0-cd1/lib/manage/update.sh")).unwrap();
    assert!(upd.contains("l10\n# Managed by Crewdeck"), "{upd}");

    let r = rollback::rollback(&env).unwrap();
    assert_eq!(r.to.version, "1.75.0-cd1");
    assert_eq!(link(&env, "current").as_deref(), Some("mole-1.75.0-cd1"));
}

#[test]
fn explicit_version_pins_an_older_tag_but_default_refuses_to_go_back() {
    let t = tmp("up-pin");
    let s = series(1, true, None);
    let newer = Fake::new("1.76.0", Variant::Base).serve();
    run(
        &macos_env(t.path(), &newer),
        &s,
        &upstream_args_for("V1.76.0"),
    )
    .unwrap();

    let older = Fake::new("1.75.0", Variant::Base).serve();
    let env = macos_env(t.path(), &older);
    let before = snapshot(&env);
    match expect_err(run(&env, &s, &upstream_args())) {
        Error::CorePackageNotFound(m) => assert!(m.contains("más antigua"), "{m}"),
        e => panic!("{e:?}"),
    }
    assert_eq!(snapshot(&env), before);
    let args = CoreArgs {
        version: Some("1.75.0".to_string()),
        ..upstream_args()
    };
    let u = run(&env, &s, &args).unwrap();
    assert_eq!(u.to.version, "1.75.0-cd1");
    assert_eq!(link(&env, "previous").as_deref(), Some("mole-1.76.0-cd1"));
}

#[test]
fn status_reads_only_the_release_list_and_reports_version_and_level() {
    let t = tmp("up-status");
    let srv = Fake::new("1.76.0", Variant::Base).serve();
    let env = macos_env(t.path(), &srv);
    let st = status::status(&env, &cfg(), &upstream_args()).unwrap();
    assert_eq!(st.source.as_ref().unwrap().location, "github:tw93/Mole");
    assert_eq!(st.source.as_ref().unwrap().kind, "github");
    assert_eq!(st.available.version.as_deref(), Some("1.76.0-cd1"));
    assert_eq!(st.available.newer, Some(true));
    assert_eq!(st.available.compatible, Some(true));
    assert_eq!(
        srv.paths().len(),
        1,
        "solo la lista de releases: {:?}",
        srv.paths()
    );
}

// ---------------------------------------------------------------------------------------------
// Parches que no aplican

#[test]
fn conflicting_patch_aborts_naming_patch_and_version_and_touches_nothing() {
    let t = tmp("up-conflict");
    let s = series(1, true, None);
    let ok = Fake::new("1.75.0", Variant::Base).serve();
    run(&macos_env(t.path(), &ok), &s, &upstream_args()).unwrap();

    let bad = Fake::new("1.76.0", Variant::Conflict).serve();
    let env = macos_env(t.path(), &bad);
    let before = snapshot(&env);
    match expect_err(run(&env, &s, &upstream_args_for("V1.76.0"))) {
        Error::CoreIncompatible(m) => {
            assert!(m.contains(P1), "{m}");
            assert!(m.contains("1.76.0"), "{m}");
            assert!(m.contains("scripts/update-mole.sh patches"), "{m}");
            assert!(m.contains("sigue la versión anterior"), "{m}");
        }
        e => panic!("{e:?}"),
    }
    assert_eq!(snapshot(&env), before);
    assert_eq!(link(&env, "current").as_deref(), Some("mole-1.75.0-cd1"));
}

#[test]
fn fuzz_is_allowed_only_up_to_the_series_limit() {
    let t = tmp("up-fuzz");
    let srv = Fake::new("1.76.0", Variant::Fuzz2).serve();
    let env = macos_env(t.path(), &srv);
    // Límite 1: el contexto cambió en dos líneas y no se acepta.
    match expect_err(run(
        &env,
        &series(1, true, None),
        &upstream_args_for("V1.76.0"),
    )) {
        Error::CoreIncompatible(m) => assert!(m.contains(P1), "{m}"),
        e => panic!("{e:?}"),
    }
    assert_eq!(link(&env, "current"), None);
    // Con fuzz 2 sí entra: la prueba demuestra que el rechazo de arriba es por el límite.
    let u = run(&env, &series(2, true, None), &upstream_args_for("V1.76.0")).unwrap();
    assert_eq!(u.to.version, "1.76.0-cd1");
}

#[test]
fn smoke_failure_on_clean_json_aborts_and_keeps_the_installed_tree() {
    let t = tmp("up-smoke");
    let ok = Fake::new("1.75.0", Variant::Base).serve();
    run(
        &macos_env(t.path(), &ok),
        &series(1, true, None),
        &upstream_args(),
    )
    .unwrap();

    let srv = Fake::new("1.76.0", Variant::Base).serve();
    let env = macos_env(t.path(), &srv);
    let before = snapshot(&env);
    // Los parches aplican, pero 0002 ya no da el JSON: el smoke lo caza.
    match expect_err(run(
        &env,
        &series(1, false, None),
        &upstream_args_for("V1.76.0"),
    )) {
        Error::CoreSmokeFailed { step, .. } => assert_eq!(step, "clean_json"),
        e => panic!("{e:?}"),
    }
    assert_eq!(snapshot(&env), before);
}

#[test]
fn clean_may_probe_sudo_with_n_but_never_escalate() {
    let body = CLEAN_NEW.strip_prefix("#!/bin/sh\n").unwrap();
    let probe = format!("#!/bin/sh\nsudo -n -v || true\nsudo -n lsof -F pu -p 1 || true\n{body}");
    let t = tmp("up-sudo-probe");
    let srv = Fake::new("1.75.0", Variant::Base).serve();
    let env = macos_env(t.path(), &srv);
    let u = run(&env, &series_with_clean(1, &probe, None), &upstream_args()).unwrap();
    assert_eq!(u.smoke.clean_json, Some(true));

    let escalate = format!("#!/bin/sh\nsudo touch /crewdeck-test-escalation || true\n{body}");
    let t = tmp("up-sudo-escalate");
    let env = macos_env(t.path(), &srv);
    match expect_err(run(
        &env,
        &series_with_clean(1, &escalate, None),
        &upstream_args(),
    )) {
        Error::CoreSmokeFailed { step, detail } => {
            assert_eq!(step, "clean_json");
            assert!(
                detail.contains("touch /crewdeck-test-escalation"),
                "{detail}"
            );
        }
        e => panic!("{e:?}"),
    }
    assert_eq!(link(&env, "current"), None);
}

// ---------------------------------------------------------------------------------------------
// Integridad y red

#[test]
fn wrong_sha256_of_the_binaries_aborts() {
    let t = tmp("up-hash");
    let mut f = Fake::new("1.75.0", Variant::Base);
    f.sums = Some(format!(
        "{}  binaries-darwin-arm64.tar.gz\n",
        "0".repeat(64)
    ));
    let srv = f.serve();
    let env = macos_env(t.path(), &srv);
    match expect_err(run(&env, &series(1, true, None), &upstream_args())) {
        Error::CoreIntegrityFailed(m) => assert!(m.contains("SHA256"), "{m}"),
        e => panic!("{e:?}"),
    }
    assert_eq!(link(&env, "current"), None);
    assert!(!env.datos.join("mole-1.75.0-cd1").exists());
}

#[test]
fn sha256sums_without_the_binaries_line_aborts() {
    let t = tmp("up-nolist");
    let mut f = Fake::new("1.75.0", Variant::Base);
    f.sums = Some(format!("{}  otra-cosa\n", "1".repeat(64)));
    let env = macos_env(t.path(), &f.serve());
    match expect_err(run(&env, &series(1, true, None), &upstream_args())) {
        Error::CoreIntegrityFailed(m) => assert!(m.contains("no figura"), "{m}"),
        e => panic!("{e:?}"),
    }
}

#[test]
fn moved_tag_is_rejected_against_the_tested_commit() {
    let t = tmp("up-moved");
    let f = Fake::new("1.75.0", Variant::Base);
    let env = macos_env(t.path(), &f.serve());
    let s = series(1, true, Some(("V1.75.0", &"a".repeat(40))));
    match expect_err(run(&env, &s, &upstream_args())) {
        Error::CoreIntegrityFailed(m) => assert!(m.contains("probó"), "{m}"),
        e => panic!("{e:?}"),
    }
    // El mismo tag con el commit correcto sí entra.
    let s = series(1, true, Some(("V1.75.0", &f.commit)));
    assert!(run(&env, &s, &upstream_args()).is_ok());
}

#[test]
fn untested_tag_is_refused_without_explicit_confirmation_and_downloads_nothing() {
    let t = tmp("up-untested");
    let srv = Fake::new("1.75.0", Variant::Base).serve();
    let env = macos_env(t.path(), &srv);
    let before = snapshot(&env);
    let want = "tag no probado: V1.75.0; origen GitHub por TLS sin verificación de código; usa --allow-untested-tag V1.75.0 o espera a que se pruebe";
    // Sin confirmación, o confirmando otro tag: se rechaza con el texto exacto.
    for args in [plain_args(), upstream_args_for("V1.99.0")] {
        match expect_err(run(&env, &series(1, true, None), &args)) {
            Error::CoreIncompatible(m) => assert_eq!(m, want),
            e => panic!("{e:?}"),
        }
    }
    assert_eq!(snapshot(&env), before);
    assert_eq!(link(&env, "current"), None);
    // Solo se pidió la lista de releases: ni el zip del código ni los binarios.
    assert!(
        srv.paths().iter().all(|p| p.contains("/releases?")),
        "{:?}",
        srv.paths()
    );
}

#[test]
fn confirming_the_tag_installs_it_with_or_without_the_v_prefix() {
    for (tag, name) in [("V1.75.0", "up-allow-v"), ("1.75.0", "up-allow-bare")] {
        let t = tmp(name);
        let srv = Fake::new("1.75.0", Variant::Base).serve();
        let env = macos_env(t.path(), &srv);
        let u = run(&env, &series(1, true, None), &upstream_args_for(tag)).unwrap();
        assert_eq!(u.to.version, "1.75.0-cd1");
    }
}

#[test]
fn a_tested_tag_installs_without_any_confirmation() {
    let t = tmp("up-tested");
    let f = Fake::new("1.75.0", Variant::Base);
    let env = macos_env(t.path(), &f.serve());
    let s = series(1, true, Some(("V1.75.0", &f.commit)));
    let u = run(&env, &s, &plain_args()).unwrap();
    assert_eq!(u.result, UpdateResult::Updated);
}

#[test]
fn smoke_of_an_untested_tag_runs_with_a_scratch_home_and_a_tested_one_does_not() {
    // `mo` falso que exige un HOME de scratch (`.../crewdeck-smoke-*/home`).
    let mut f = Fake::new("1.75.0", Variant::Base);
    f.strict_home = true;
    let t = tmp("up-iso");
    let env = macos_env(t.path(), &f.serve());
    let u = run(&env, &series(1, true, None), &upstream_args()).unwrap();
    assert_eq!(u.smoke.clean_json, Some(true));

    // El mismo `mo` con un tag probado (sin aislar) ve el HOME real y el smoke lo caza: el
    // aislamiento es exactamente lo que añade `--allow-untested-tag`.
    let t = tmp("up-iso-tested");
    let env = macos_env(t.path(), &f.serve());
    let s = series(1, true, Some(("V1.75.0", &f.commit)));
    match expect_err(run(&env, &s, &plain_args())) {
        Error::CoreSmokeFailed { step, .. } => assert_eq!(step, "version"),
        e => panic!("{e:?}"),
    }
}

#[test]
fn wrong_architecture_and_linux_are_clear_errors() {
    let t = tmp("up-arch");
    let srv = Fake::new("1.75.0", Variant::Base).serve(); // solo arm64
    let mut env = macos_env(t.path(), &srv);
    env.platform.arch = "x86_64".to_string();
    match expect_err(run(&env, &series(1, true, None), &upstream_args())) {
        Error::CorePackageNotFound(m) => assert!(m.contains("binaries-darwin-amd64.tar.gz"), "{m}"),
        e => panic!("{e:?}"),
    }
    let after_arch = srv.paths().len();
    env.platform = Platform {
        os: "linux".to_string(),
        arch: "aarch64".to_string(),
    };
    match expect_err(run(&env, &series(1, true, None), &upstream_args())) {
        Error::CorePackageNotFound(m) => {
            assert!(m.contains("solo trae binarios para macOS"), "{m}");
            assert!(m.contains("--from"), "{m}");
        }
        e => panic!("{e:?}"),
    }
    assert_eq!(
        srv.paths().len(),
        after_arch,
        "Linux se rechaza sin ninguna petición"
    );
}

#[test]
fn rate_limit_and_unreachable_api_are_clear() {
    let t = tmp("up-rate");
    let mut f = Fake::new("1.75.0", Variant::Base);
    f.rate_limit = true;
    let env = macos_env(t.path(), &f.serve());
    match expect_err(run(&env, &series(1, true, None), &upstream_args())) {
        Error::CoreSourceUnavailable(m) => assert!(m.contains("límite de peticiones"), "{m}"),
        e => panic!("{e:?}"),
    }
    // Sin red: nadie escucha en el puerto.
    let mut env = macos_env(t.path(), &Fake::new("1.75.0", Variant::Base).serve());
    env.github_api = Some("http://127.0.0.1:9".to_string());
    assert!(matches!(
        expect_err(run(&env, &series(1, true, None), &upstream_args())),
        Error::CoreSourceUnavailable(_)
    ));
    // `status` no tumba: informa el error.
    let st = status::status(&env, &cfg(), &upstream_args()).unwrap();
    assert_eq!(
        st.available.error.as_deref(),
        Some("core_source_unavailable")
    );
}

#[test]
fn interrupted_download_leaves_nothing_behind() {
    let t = tmp("up-cut");
    let ok = Fake::new("1.75.0", Variant::Base).serve();
    run(
        &macos_env(t.path(), &ok),
        &series(1, true, None),
        &upstream_args(),
    )
    .unwrap();

    let mut f = Fake::new("1.76.0", Variant::Base);
    f.truncate_bins = true;
    let env = macos_env(t.path(), &f.serve());
    let before = snapshot(&env);
    match expect_err(run(
        &env,
        &series(1, true, None),
        &upstream_args_for("V1.76.0"),
    )) {
        Error::CoreSourceUnavailable(m) => assert!(m.contains("se cortó la descarga"), "{m}"),
        Error::CoreIntegrityFailed(_) => {}
        e => panic!("{e:?}"),
    }
    assert_eq!(snapshot(&env), before);
}

// ---------------------------------------------------------------------------------------------
// Archivos maliciosos

fn top() -> String {
    format!(
        "tw93-Mole-{}",
        &Fake::new("1.75.0", Variant::Base).commit[..7]
    )
}

fn malicious_zip(extra: impl Fn(&mut zip::ZipWriter<std::io::Cursor<Vec<u8>>>)) -> Vec<u8> {
    let f = Fake::new("1.75.0", Variant::Base);
    zip_bytes(&f.commit, &code_files("1.75.0", Variant::Base), extra)
}

fn expect_unsafe(tag: &str, zip: Option<Vec<u8>>, bins: Option<Vec<u8>>) -> String {
    let t = tmp(tag);
    let mut f = Fake::new("1.75.0", Variant::Base);
    f.zip = zip;
    if let Some(b) = bins {
        f.sums = Some(format!(
            "{}  binaries-darwin-arm64.tar.gz\n",
            sha256_hex(&b)
        ));
        f.bins = Some(b);
    }
    let env = macos_env(t.path(), &f.serve());
    let e = expect_err(run(&env, &series(1, true, None), &upstream_args()));
    assert_eq!(link(&env, "current"), None);
    assert!(!env.datos.join("mole-1.75.0-cd1").exists());
    // Nada se escribió fuera de <datos> (ni al lado, ni en el HOME).
    assert!(!t.path().join("evil").exists() && !t.path().join("home/evil").exists());
    match e {
        Error::CoreIntegrityFailed(m) => m,
        other => panic!("{other:?}"),
    }
}

#[test]
fn malicious_zip_path_traversal_and_absolute_paths_are_rejected() {
    use zip::write::SimpleFileOptions;
    let m = expect_unsafe(
        "up-zip-dots",
        Some(malicious_zip(|w| {
            w.start_file(
                format!("{}/../../evil", top()),
                SimpleFileOptions::default(),
            )
            .unwrap();
            w.write_all(b"x").unwrap();
        })),
        None,
    );
    assert!(m.contains("inseguro"), "{m}");
    let m = expect_unsafe(
        "up-zip-abs",
        Some(malicious_zip(|w| {
            w.start_file("/tmp/evil", SimpleFileOptions::default())
                .unwrap();
            w.write_all(b"x").unwrap();
        })),
        None,
    );
    assert!(m.contains("inseguro"), "{m}");
}

#[test]
fn malicious_zip_symlink_inside_the_install_set_is_rejected() {
    use zip::write::SimpleFileOptions;
    let m = expect_unsafe(
        "up-zip-link",
        Some(malicious_zip(|w| {
            w.add_symlink(
                format!("{}/lib/enlace", top()),
                "/etc/passwd",
                SimpleFileOptions::default(),
            )
            .unwrap();
        })),
        None,
    );
    assert!(m.contains("enlace simbólico"), "{m}");
}

#[test]
fn zip_without_the_github_commit_comment_is_rejected() {
    let f = Fake::new("1.75.0", Variant::Base);
    let mut files = code_files("1.75.0", Variant::Base);
    files.truncate(3);
    // El comentario del zip no es un commit.
    let bad = zip_bytes(&f.commit, &files, |_| {});
    let mut raw = bad.clone();
    let n = raw.len();
    raw[n - 40..].copy_from_slice(&[b'z'; 40]);
    let m = expect_unsafe("up-zip-nocomment", Some(raw), None);
    assert!(m.contains("commit"), "{m}");
}

#[test]
fn zip_with_wrong_declared_version_is_rejected() {
    let f = Fake::new("1.75.0", Variant::Base);
    let zip = zip_bytes(&f.commit, &code_files("1.99.9", Variant::Base), |_| {});
    let m = expect_unsafe("up-zip-version", Some(zip), None);
    assert!(m.contains("dice la versión 1.99.9"), "{m}");
}

#[test]
fn malicious_binaries_tar_is_rejected() {
    for (tag, entries) in [
        (
            "up-tar-dots",
            vec![("../evil", tar::EntryType::Regular, "", &b"x"[..])],
        ),
        (
            "up-tar-link",
            vec![(
                "analyze-darwin-arm64",
                tar::EntryType::Symlink,
                "/etc/passwd",
                &b""[..],
            )],
        ),
        (
            "up-tar-extra",
            vec![
                (
                    "analyze-darwin-arm64",
                    tar::EntryType::Regular,
                    "",
                    &b"x"[..],
                ),
                (
                    "status-darwin-arm64",
                    tar::EntryType::Regular,
                    "",
                    &b"x"[..],
                ),
                ("otro", tar::EntryType::Regular, "", &b"x"[..]),
            ],
        ),
        (
            "up-tar-missing",
            vec![(
                "analyze-darwin-arm64",
                tar::EntryType::Regular,
                "",
                &b"x"[..],
            )],
        ),
    ] {
        let m = expect_unsafe(tag, None, Some(raw_tar(&entries)));
        assert!(m.contains("binaries-darwin-arm64.tar.gz"), "{tag}: {m}");
    }
}

// ---------------------------------------------------------------------------------------------
// Serie embebida y utilidades

#[test]
fn embedded_series_is_valid_and_matches_the_vendor_patches() {
    let s = Series::embedded();
    assert_eq!(s.level, 1);
    assert_eq!(s.patches[0].name, P1);
    assert_eq!(s.patches[1].name, P2);
    assert!(s.tested_commit("V1.75.0").is_some());
    // Los parches del cliente son los mismos que `build-mole.sh` aplica al paquete propio.
    let vendor = Path::new(env!("CARGO_MANIFEST_DIR")).join("../vendor/patches/macos");
    if vendor.is_dir() {
        for p in &s.patches {
            let v = std::fs::read(vendor.join(&p.name)).unwrap();
            assert_eq!(
                sha256_hex(&v),
                p.sha256,
                "{} difiere de vendor/patches/macos",
                p.name
            );
        }
    }
}

#[test]
fn version_helpers() {
    assert_eq!(upstream_version("V1.75.0").as_deref(), Some("1.75.0"));
    for bad in [
        "V0.8.0-linux",
        "V1.2.3-windows",
        "nightly",
        "1.75.0",
        "V1.75",
        "V1.x.0",
    ] {
        assert_eq!(upstream_version(bad), None, "{bad}");
    }
    assert_eq!(display_version("1.75.0-cd1"), "1.75.0+cd1");
    assert_eq!(
        display_version("0.8.0-g5727040-cd12"),
        "0.8.0-g5727040+cd12"
    );
    assert_eq!(display_version("0.8.0"), "0.8.0");
}
