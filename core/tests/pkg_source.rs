//! Orígenes (P-17, 12.4, 12.5): formas admitidas, `http` solo a loopback, token de GitHub y
//! redirecciones. El «GitHub» es un servidor de la biblioteca estándar en `127.0.0.1`.

#[path = "fixtures/pkg/support.rs"]
mod support;

use crewdeck_core::config::Config;
use crewdeck_core::error::Error;
use crewdeck_core::pkg::source::{self, check_url, Kind, Origin, Source, SMALL_LIMIT};
use std::os::unix::fs::PermissionsExt;
use support::*;

#[test]
fn locations_parse_by_form() {
    let p = |s: &str| Source::parse(s, "flag");
    assert_eq!(
        p("/media/usb/dist/core/linux/").unwrap().kind,
        Kind::Folder("/media/usb/dist/core/linux/".into())
    );
    assert_eq!(p("file:///x/y").unwrap().kind, Kind::Folder("/x/y".into()));
    assert_eq!(
        p("https://ejemplo.org/core/linux").unwrap().kind,
        Kind::Url("https://ejemplo.org/core/linux/".into())
    );
    assert_eq!(
        p("http://127.0.0.1:8000/core/linux/")
            .unwrap()
            .contract()
            .kind,
        "https"
    );
    assert_eq!(
        p("github:prueba/crewdeck").unwrap().kind,
        Kind::Github {
            owner: "prueba".into(),
            repo: "crewdeck".into()
        }
    );
    assert_eq!(
        p("github:prueba/crewdeck").unwrap().contract().kind,
        "github"
    );
    assert_eq!(p("/x").unwrap().contract().kind, "folder");
    for bad in [
        "github:solo",
        "github:a/b/c",
        "github:../x",
        "ftp://x/y",
        "s3://b/k",
    ] {
        assert!(
            matches!(p(bad), Err(Error::CoreSourceUnavailable(_))),
            "{bad}"
        );
    }
}

#[test]
fn plain_http_is_only_for_loopback() {
    for ok in [
        "https://ejemplo.org/x",
        "http://localhost/x",
        "http://LOCALHOST:8000/x",
        "http://127.0.0.1:8000/x",
        "http://[::1]:8000/x",
        "http://127.0.0.1",
    ] {
        assert!(check_url(ok).is_ok(), "{ok}");
    }
    for bad in [
        "http://ejemplo.org/x",
        "http://127.0.0.1.evil.org/x",
        "http://localhost.evil.org/x",
        "http://127.0.0.1@evil.org/x",
        "http://user:pw@127.0.0.1/x",
        "http://127.0.0.2/x",
        "http://127.0.0.1:/x",
        "http://127.0.0.1:80x/x",
        "http:///x",
        "gopher://127.0.0.1/",
    ] {
        assert!(check_url(bad).is_err(), "{bad}");
    }
}

#[test]
fn origin_precedence_is_flag_then_config_then_default() {
    let t = tmp("prec");
    let mut env = env_in(t.path());
    env.default_source = Some("github:u/crewdeck".into());
    let mut cfg = Config::default();
    let from = |flag: Option<&str>, cfg: &Config, env: &_| {
        source::resolve(env, cfg, flag)
            .unwrap()
            .map(|s| (s.from, s.location))
    };
    assert_eq!(
        from(None, &cfg, &env),
        Some(("default", "github:u/crewdeck".into()))
    );
    cfg.core_source = Some("/dist/core/linux".into());
    assert_eq!(
        from(None, &cfg, &env),
        Some(("config", "/dist/core/linux".into()))
    );
    assert_eq!(
        from(Some("/otra"), &cfg, &env),
        Some(("flag", "/otra".into()))
    );
    env.default_source = None;
    cfg.core_source = None;
    assert_eq!(from(None, &cfg, &env), None);
    assert!(matches!(
        source::require(None),
        Err(Error::CoreSourceUnavailable(_))
    ));
}

#[test]
fn token_comes_only_from_the_variable_or_a_private_file() {
    let t = tmp("token");
    let mut env = env_in(t.path());
    assert!(source::load_token(&env).unwrap().is_none());

    let file = source::token_path(&env).unwrap();
    std::fs::create_dir_all(file.parent().unwrap()).unwrap();
    std::fs::write(&file, "ghp_secreto\n").unwrap();
    for (mode, ok) in [
        (0o600, true),
        (0o400, true),
        (0o644, false),
        (0o640, false),
        (0o660, false),
    ] {
        std::fs::set_permissions(&file, std::fs::Permissions::from_mode(mode)).unwrap();
        match source::load_token(&env) {
            Ok(Some((tok, origin))) => {
                assert!(ok, "{mode:o}");
                assert_eq!(tok, "ghp_secreto");
                assert_eq!(origin, source::TokenOrigin::File(file.clone()));
            }
            Err(Error::CoreCredentialsInvalid(m)) => {
                assert!(!ok, "{mode:o}");
                assert!(
                    !m.contains("ghp_secreto"),
                    "el token no sale en el error: {m}"
                );
            }
            other => panic!("{mode:o}: {other:?}"),
        }
    }

    // Otro dueño: se simula con un euid distinto del real.
    std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o600)).unwrap();
    let mut stranger = env.clone();
    stranger.euid = env.euid + 1;
    assert!(
        matches!(source::load_token(&stranger), Err(Error::CoreCredentialsInvalid(m)) if m.contains("no es de tu usuario"))
    );

    // Fichero con más de un valor: no se adivina.
    std::fs::write(&file, "dos palabras\n").unwrap();
    assert!(matches!(
        source::load_token(&env),
        Err(Error::CoreCredentialsInvalid(_))
    ));

    // La variable gana y no mira el fichero (aunque esté abierto).
    std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o644)).unwrap();
    env.token_env = Some("desde-variable".into());
    let (tok, origin) = source::load_token(&env).unwrap().unwrap();
    assert_eq!(
        (tok.as_str(), origin),
        ("desde-variable", source::TokenOrigin::Env)
    );
}

#[test]
fn folder_and_url_origins_read_pieces_and_report_missing_ones() {
    let t = tmp("origin");
    let spec = Spec::new("0.8.0-cd1");
    let dir = package(t.path(), "o", &spec, None);
    let env = env_in(t.path());

    let folder = Origin::open(
        &env,
        &Source::parse(dir.to_str().unwrap(), "flag").unwrap(),
        None,
    )
    .unwrap();
    assert!(folder
        .get("index.json", SMALL_LIMIT)
        .unwrap()
        .starts_with(b"{"));
    assert!(folder
        .get_optional("SHA256SUMS.minisig", SMALL_LIMIT)
        .unwrap()
        .is_none());
    assert!(matches!(
        folder.get("nada", SMALL_LIMIT),
        Err(Error::CoreSourceUnavailable(_))
    ));
    assert!(matches!(
        folder.get("../x", SMALL_LIMIT),
        Err(Error::Internal(_))
    ));
    assert!(matches!(
        folder.get("SHA256SUMS", 10),
        Err(Error::CoreIntegrityFailed(_))
    ));
    let dest = t.path().join("bajado");
    let (sha, n) = folder
        .download(&spec.archive_name(), &dest, 1 << 30)
        .unwrap();
    assert_eq!(n, std::fs::metadata(&dest).unwrap().len());
    assert_eq!(
        sha,
        crewdeck_core::pkg::util::sha256_hex(&std::fs::read(&dest).unwrap())
    );
    assert!(Origin::open(&env, &Source::parse("/no/existe", "flag").unwrap(), None).is_err());

    let srv = serve_dir(&dir);
    let url = Source::parse(&format!("{}/", srv.url()), "flag").unwrap();
    let http = Origin::open(&env, &url, None).unwrap();
    assert_eq!(
        http.get("index.json", SMALL_LIMIT).unwrap(),
        folder.get("index.json", SMALL_LIMIT).unwrap()
    );
    assert!(http
        .get_optional("SHA256SUMS.minisig", SMALL_LIMIT)
        .unwrap()
        .is_none());
    assert!(
        matches!(http.get("nada", SMALL_LIMIT), Err(Error::CoreSourceUnavailable(m)) if m.contains("no tiene"))
    );
    // Sin token en orígenes que no son de GitHub.
    assert!(srv.auth_headers().iter().all(Option::is_none));
}

// ---------------------------------------------------------------------------------------------
// GitHub simulado

struct Gh {
    api: Server,
    storage: Server,
    spec_old: Spec,
    spec_new: Spec,
}

/// `api` (127.0.0.1) lista dos releases y responde 302 a `storage` (`localhost`, otra máquina
/// para la regla del token) en la descarga de assets.
fn github(t: &std::path::Path) -> Gh {
    let (spec_old, spec_new) = (Spec::new("0.8.0-cd1"), Spec::new("0.8.0-g5727040-cd1"));
    let old = package(t, "old", &spec_old, None);
    let new = package(t, "new", &spec_new, None);
    let storage = Server::start({
        let (old, new) = (old.clone(), new.clone());
        move |path| {
            // /<carpeta>/<nombre>
            let mut it = path.trim_start_matches('/').splitn(2, '/');
            let (d, n) = (it.next().unwrap_or(""), it.next().unwrap_or(""));
            let dir = if d == "old" { &old } else { &new };
            match std::fs::read(dir.join(n)) {
                Ok(b) => Reply::ok(b),
                Err(_) => Reply::status(404),
            }
        }
    });
    let sp = storage.port;
    let mut assets = std::collections::BTreeMap::new();
    let mut id = 100u64;
    let mut release = |tag: &str, dir: &str, spec: &Spec| {
        let mut list = vec![];
        for n in std::fs::read_dir(t.join(dir)).unwrap() {
            let n = n.unwrap().file_name().into_string().unwrap();
            id += 1;
            assets.insert(id, format!("{dir}/{n}"));
            list.push(serde_json::json!({"id": id, "name": n}));
        }
        let _ = spec;
        serde_json::json!({"tag_name": tag, "draft": false, "assets": list})
    };
    let os = spec_old.os.clone();
    let other = if os == "linux" { "macos" } else { "linux" };
    let releases = serde_json::json!([
        release(&format!("core-{os}-0.8.0-cd1"), "old", &spec_old),
        release(&format!("core-{os}-0.8.0-g5727040-cd1"), "new", &spec_new),
        serde_json::json!({"tag_name": format!("core-{os}-9.9.9-cd1"), "draft": true, "assets": []}),
        serde_json::json!({"tag_name": format!("core-{other}-9.9.9-cd1"), "draft": false, "assets": []}),
        serde_json::json!({"tag_name": "v1", "draft": false, "assets": []})
    ]);
    let api = Server::start(move |path| {
        if path.starts_with("/repos/prueba/crewdeck/releases?") {
            Reply::ok(serde_json::to_vec(&releases).unwrap())
        } else if let Some(id) = path.strip_prefix("/repos/prueba/crewdeck/releases/assets/") {
            let target = &assets[&id.parse::<u64>().unwrap()];
            Reply::status(302).with("Location", &format!("http://localhost:{sp}/{target}"))
        } else {
            Reply::status(404)
        }
    });
    Gh {
        api,
        storage,
        spec_old,
        spec_new,
    }
}

fn gh_env(t: &std::path::Path, gh: &Gh) -> crewdeck_core::pkg::Env {
    let mut env = env_in(t);
    env.github_api = Some(gh.api.url());
    env
}

#[test]
fn github_picks_the_newest_core_release_or_the_one_asked_for() {
    let t = tmp("gh1");
    let gh = github(t.path());
    let env = gh_env(t.path(), &gh);
    let src = Source::parse("github:prueba/crewdeck", "flag").unwrap();

    let o = Origin::open(&env, &src, None).unwrap();
    assert_eq!(o.version_hint(), Some(gh.spec_new.version.as_str()));
    assert!(o
        .asset_ending(&format!(
            "-{}-{}.manifest.json",
            env.platform.os, env.platform.arch
        ))
        .is_some());
    let o = Origin::open(&env, &src, Some("0.8.0-cd1")).unwrap();
    assert_eq!(o.version_hint(), Some(gh.spec_old.version.as_str()));
    assert!(matches!(
        Origin::open(&env, &src, Some("7.7.7-cd1")),
        Err(Error::CorePackageNotFound(_))
    ));
    // Una pieza se baja por la API (asset) y el 302 lleva a otra máquina.
    assert!(o.get("index.json", SMALL_LIMIT).unwrap().starts_with(b"{"));
    assert!(o
        .get_optional("SHA256SUMS.minisig", SMALL_LIMIT)
        .unwrap()
        .is_none());
    let accept: Vec<_> = gh
        .api
        .seen
        .lock()
        .unwrap()
        .iter()
        .filter_map(|s| s.accept.clone())
        .collect();
    assert!(accept.iter().any(|a| a == "application/octet-stream"));
    assert!(accept.iter().any(|a| a == "application/vnd.github+json"));
}

#[test]
fn github_token_goes_only_to_the_api_machine_never_after_a_redirect() {
    let t = tmp("gh2");
    let gh = github(t.path());
    let mut env = gh_env(t.path(), &gh);
    env.token_env = Some("ghp_token_de_prueba".into());
    let src = Source::parse("github:prueba/crewdeck", "flag").unwrap();
    let o = Origin::open(&env, &src, None).unwrap();
    o.get("SHA256SUMS", SMALL_LIMIT).unwrap();

    let api = gh.api.auth_headers();
    assert!(
        api.len() >= 2
            && api
                .iter()
                .all(|a| a.as_deref() == Some("Bearer ghp_token_de_prueba")),
        "{api:?}"
    );
    let storage = gh.storage.auth_headers();
    assert!(
        !storage.is_empty() && storage.iter().all(Option::is_none),
        "{storage:?}"
    );
}

#[test]
fn github_with_an_open_token_file_sends_nothing() {
    let t = tmp("gh3");
    let gh = github(t.path());
    let env = gh_env(t.path(), &gh);
    let file = source::token_path(&env).unwrap();
    std::fs::create_dir_all(file.parent().unwrap()).unwrap();
    std::fs::write(&file, "ghp_x\n").unwrap();
    std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o644)).unwrap();
    let src = Source::parse("github:prueba/crewdeck", "flag").unwrap();
    assert!(matches!(
        Origin::open(&env, &src, None),
        Err(Error::CoreCredentialsInvalid(_))
    ));
    assert!(gh.api.paths().is_empty() && gh.storage.paths().is_empty());
}

#[test]
fn github_rate_limit_reports_the_reset_time_and_the_api_must_be_https_or_loopback() {
    let t = tmp("gh4");
    let api = Server::start(|_| {
        Reply::status(403)
            .with("x-ratelimit-remaining", "0")
            .with("x-ratelimit-reset", "1796222163")
    });
    let mut env = env_in(t.path());
    env.github_api = Some(api.url());
    let src = Source::parse("github:prueba/crewdeck", "flag").unwrap();
    match Origin::open(&env, &src, None) {
        Err(Error::CoreSourceUnavailable(m)) => {
            assert!(m.contains("2026-12-02T14:36:03Z"), "{m}");
        }
        other => panic!("{:?}", other.err()),
    }
    let plain = Server::start(|_| Reply::status(403));
    env.github_api = Some(plain.url());
    assert!(
        matches!(Origin::open(&env, &src, None), Err(Error::CoreSourceUnavailable(m)) if m.contains("403"))
    );
    env.github_api = Some("http://api.ejemplo.org".into());
    assert!(
        matches!(Origin::open(&env, &src, None), Err(Error::CoreSourceUnavailable(m)) if m.contains("solo se acepta hacia localhost"))
    );
    let missing = Server::start(|_| Reply::status(404));
    env.github_api = Some(missing.url());
    assert!(
        matches!(Origin::open(&env, &src, None), Err(Error::CoreSourceUnavailable(m)) if m.contains("no existe"))
    );
}

#[test]
fn redirects_to_a_non_loopback_http_machine_are_refused() {
    let t = tmp("redir");
    let hop = Server::start(|_| Reply::status(302).with("Location", "http://ejemplo.org/x"));
    let env = env_in(t.path());
    let src = Source::parse(&format!("{}/", hop.url()), "flag").unwrap();
    let o = Origin::open(&env, &src, None).unwrap();
    assert!(
        matches!(o.get("SHA256SUMS", SMALL_LIMIT), Err(Error::CoreSourceUnavailable(m)) if m.contains("localhost"))
    );
    let ring = Server::start(|_| Reply::status(302).with("Location", "/otra"));
    let src = Source::parse(&format!("{}/", ring.url()), "flag").unwrap();
    let o = Origin::open(&env, &src, None).unwrap();
    assert!(
        matches!(o.get("SHA256SUMS", SMALL_LIMIT), Err(Error::CoreSourceUnavailable(m)) if m.contains("redirecciones"))
    );
}

#[test]
fn debug_of_env_never_prints_the_token() {
    let t = tmp("debug-token");
    let mut env = env_in(t.path());
    env.token_env = Some("ghp_valor_secreto_de_prueba".into());
    let shown = format!("{env:?}");
    assert!(!shown.contains("ghp_valor_secreto_de_prueba"), "{shown}");
    assert!(shown.contains("token_env"), "{shown}");
}
