//! `core update`, `core rollback` y `core status` (12.8) contra orígenes de carpeta y HTTP
//! locales, con paquetes falsos pero completos (`mo` es un script `sh`). Los 12 escenarios en
//! Debian con el Mole real están en `tests/docker/core/run.sh`.

#[path = "fixtures/pkg/support.rs"]
mod support;

use crewdeck_core::backend::nosudo;
use crewdeck_core::contract::{CoreUpdate, UpdateResult};
use crewdeck_core::error::Error;
use crewdeck_core::pkg::util::sha256_hex;
use crewdeck_core::pkg::{self, install, rollback, status, CoreArgs, Env, Lock};
use std::path::{Path, PathBuf};
use support::*;

fn from(dir: &Path) -> CoreArgs {
    CoreArgs {
        from: Some(dir.to_str().unwrap().to_string()),
        ..CoreArgs::default()
    }
}

fn update(env: &Env, dir: &Path) -> Result<CoreUpdate, Error> {
    install::update(env, &cfg(), &from(dir))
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
        "{names:?} current={:?} previous={:?} staging={:?}",
        link(env, "current"),
        link(env, "previous"),
        std::fs::read_dir(env.staging())
            .map(|r| r.count())
            .unwrap_or(0)
    )
}

struct World {
    t: crewdeck_core::pkg::util::TempDir,
    env: Env,
    old: PathBuf,
    new: PathBuf,
}

fn world(tag: &str) -> World {
    let t = tmp(tag);
    let env = env_in(t.path());
    let old = package(t.path(), "old", &Spec::new("0.8.0-cd1"), None);
    let new = package(t.path(), "new", &Spec::new("0.8.0-g5727040-cd1"), None);
    World { t, env, old, new }
}

type Tweak = Box<dyn Fn(&mut Spec)>;

fn integrity(e: Error) -> String {
    match e {
        Error::CoreIntegrityFailed(m) => m,
        other => panic!("se esperaba core_integrity_failed y fue {other:?}"),
    }
}

#[test]
fn clean_install_leaves_current_and_no_previous() {
    let w = world("clean");
    let u = update(&w.env, &w.old).unwrap();
    assert_eq!(u.result, UpdateResult::Updated);
    assert!(u.from.is_none());
    assert_eq!(
        (u.to.version.as_str(), u.to.mole_version.as_str()),
        ("0.8.0-cd1", "0.8.0")
    );
    assert_eq!(u.signature, "unsigned");
    assert!(
        u.smoke.version
            && u.smoke.status_json
            && u.smoke.analyze_json
            && u.smoke.sudo_blocked
            && u.smoke.update_guard
    );
    assert_eq!(link(&w.env, "current").as_deref(), Some("mole-0.8.0-cd1"));
    assert_eq!(link(&w.env, "previous"), None);
    assert!(nosudo::is_intact(&w.env.datos));
    assert!(w.env.tree("0.8.0-cd1").join(pkg::INSTALLED_FILE).is_file());
    assert_eq!(std::fs::read_dir(w.env.staging()).unwrap().count(), 0);

    let i = pkg::installed_in(&w.env).unwrap().unwrap();
    assert_eq!(i, u.to);
    assert_eq!(i.path, w.env.tree("0.8.0-cd1").to_string_lossy());
    assert_eq!(i.patches.len(), 1);
}

#[test]
fn updating_to_the_same_version_changes_nothing() {
    let w = world("same");
    update(&w.env, &w.old).unwrap();
    let before = snapshot(&w.env);
    let u = update(&w.env, &w.old).unwrap();
    assert_eq!(u.result, UpdateResult::AlreadyCurrent);
    assert_eq!(u.from, Some(u.to.clone()));
    assert!(u.smoke.status_json);
    assert_eq!(snapshot(&w.env), before);
}

#[test]
fn upgrade_keeps_the_old_version_as_previous_and_cleans_older_trees() {
    let w = world("up");
    update(&w.env, &w.old).unwrap();
    let u = update(&w.env, &w.new).unwrap();
    assert_eq!(u.result, UpdateResult::Updated);
    assert_eq!(u.from.as_ref().unwrap().version, "0.8.0-cd1");
    assert_eq!(
        link(&w.env, "current").as_deref(),
        Some("mole-0.8.0-g5727040-cd1")
    );
    assert_eq!(link(&w.env, "previous").as_deref(), Some("mole-0.8.0-cd1"));

    // Una tercera versión: `previous` pasa a ser la anterior y la primera se borra.
    let mut spec = Spec::new("0.9.0-cd1");
    spec.build_rev = 1;
    let third = package(w.t.path(), "third", &spec, None);
    update(&w.env, &third).unwrap();
    assert_eq!(
        link(&w.env, "previous").as_deref(),
        Some("mole-0.8.0-g5727040-cd1")
    );
    assert!(!w.env.tree("0.8.0-cd1").exists());
    assert!(w.env.tree("0.9.0-cd1").is_dir());
}

#[test]
fn an_older_origin_needs_an_explicit_version() {
    let w = world("older");
    update(&w.env, &w.new).unwrap();
    let before = snapshot(&w.env);
    let e = update(&w.env, &w.old).unwrap_err();
    assert!(
        matches!(&e, Error::CorePackageNotFound(m) if m.contains("más antigua")),
        "{e:?}"
    );
    assert_eq!(snapshot(&w.env), before);

    let mut args = from(&w.old);
    args.version = Some("0.8.0-cd1".into());
    let u = install::update(&w.env, &cfg(), &args).unwrap();
    assert_eq!(u.result, UpdateResult::Updated);
    assert_eq!(
        link(&w.env, "previous").as_deref(),
        Some("mole-0.8.0-g5727040-cd1")
    );

    args.version = Some("9.9.9-cd1".into());
    assert!(matches!(
        install::update(&w.env, &cfg(), &args),
        Err(Error::CorePackageNotFound(_))
    ));
}

#[test]
fn a_corrupt_archive_stops_everything_and_leaves_no_trace() {
    let w = world("corrupt");
    // Primera instalación: nada que dejar.
    let spec = Spec::new("0.8.0-cd1");
    let archive = w.old.join(spec.archive_name());
    let mut bytes = std::fs::read(&archive).unwrap();
    bytes[100] ^= 0xff;
    std::fs::write(&archive, bytes).unwrap();
    let e = update(&w.env, &w.old).unwrap_err();
    assert!(integrity(e).contains("no coincide con SHA256SUMS"));
    assert_eq!(snapshot(&w.env), "[] current=None previous=None staging=0");

    // Con algo instalado, todo igual que antes.
    update(&w.env, &w.new).unwrap();
    let before = snapshot(&w.env);
    // Una versión más antigua solo se instala con `--version`; entonces se baja y se verifica.
    let args = CoreArgs {
        version: Some("0.8.0-cd1".to_string()),
        ..from(&w.old)
    };
    assert!(matches!(
        install::update(&w.env, &cfg(), &args),
        Err(Error::CoreIntegrityFailed(_))
    ));
    assert_eq!(snapshot(&w.env), before);
}

#[test]
fn sums_that_disagree_with_the_manifest_or_index_are_integrity_errors() {
    let w = world("disagree");
    let spec = Spec::new("0.8.0-cd1");
    // El manifiesto cambia tras sellar: ya no cuadra con SHA256SUMS.
    let m = w.old.join(spec.manifest_name());
    let text = std::fs::read_to_string(&m)
        .unwrap()
        .replace("\"build_rev\": 1", "\"build_rev\": 2");
    std::fs::write(&m, text).unwrap();
    assert!(integrity(update(&w.env, &w.old).unwrap_err()).contains("no coincide con SHA256SUMS"));

    // Un `index.json` que dice otra versión que el manifiesto.
    let w = world("disagree2");
    let idx = w.old.join("index.json");
    let text = std::fs::read_to_string(&idx)
        .unwrap()
        .replace("\"0.8.0-cd1\"", "\"0.8.9-cd1\"");
    std::fs::write(&idx, text).unwrap();
    seal(&w.old, None);
    assert!(integrity(update(&w.env, &w.old).unwrap_err()).contains("index.json dice"));
}

#[test]
fn the_signature_is_mandatory_when_the_binary_carries_a_key() {
    let t = tmp("sig");
    let mut env = env_in(t.path());
    let (good, other) = (key("test"), key("other"));
    env.pubkey = Some(good.line.clone());
    let spec = Spec::new("0.8.0-cd1");
    let unsigned = package(t.path(), "unsigned", &spec, None);
    let foreign = package(t.path(), "foreign", &spec, Some(&other));
    let signed = package(t.path(), "signed", &spec, Some(&good));

    assert!(integrity(update(&env, &unsigned).unwrap_err()).contains("falta SHA256SUMS.minisig"));
    assert!(integrity(update(&env, &foreign).unwrap_err()).contains("firma"));
    assert_eq!(snapshot(&env), "[] current=None previous=None staging=0");
    let u = update(&env, &signed).unwrap();
    assert_eq!(u.signature, "verified");
    assert_eq!(u.to.signature, "verified");

    // Sin clave embebida la firma presente no hace falta y el resultado lo dice.
    let t2 = tmp("sig2");
    let env2 = env_in(t2.path());
    assert_eq!(update(&env2, &unsigned).unwrap().signature, "unsigned");
}

#[test]
fn incompatible_packages_are_refused_with_the_upgrade_hint() {
    let w = world("compat");
    let mut spec = Spec::new("0.9.0-cd1");
    spec.schema_min = 2;
    let schema = package(w.t.path(), "schema", &spec, None);
    let e = update(&w.env, &schema).unwrap_err();
    assert!(
        matches!(&e, Error::CoreIncompatible(m) if m.contains("actualiza crewdeck con install.sh")),
        "{e:?}"
    );

    let mut spec = Spec::new("0.9.0-cd1");
    spec.min_crewdeck = "99.0.0".into();
    let min = package(w.t.path(), "min", &spec, None);
    assert!(
        matches!(update(&w.env, &min), Err(Error::CoreIncompatible(m)) if m.contains("crewdeck >= 99.0.0"))
    );

    // El manifiesto dice otra arquitectura que el índice que lo apunta.
    let spec = Spec::new("0.9.0-cd1");
    let dir = w.t.path().join("arch");
    let mut v = write_package(&dir, &spec);
    v["arch"] = "riscv64".into();
    write_manifest(&dir, &spec, &v);
    seal(&dir, None);
    assert!(
        matches!(update(&w.env, &dir), Err(Error::CoreIncompatible(m)) if m.contains("riscv64"))
    );

    // Sin parche obligatorio: integridad, no compatibilidad.
    let mut spec = Spec::new("0.9.0-cd1");
    spec.patches = vec!["0002-json-events.patch".into()];
    let nopatch = package(w.t.path(), "nopatch", &spec, None);
    assert!(integrity(update(&w.env, &nopatch).unwrap_err()).contains("parche obligatorio"));
    assert_eq!(snapshot(&w.env), "[] current=None previous=None staging=0");
}

fn smoke_step(e: Error) -> String {
    match e {
        Error::CoreSmokeFailed { step, .. } => step,
        other => panic!("se esperaba core_smoke_failed y fue {other:?}"),
    }
}

#[test]
fn every_smoke_step_blocks_the_switch_and_removes_the_new_tree() {
    let linux = crewdeck_core::contract::Platform::current().os == "linux";
    let guard = if linux {
        "bin/update.sh"
    } else {
        "lib/manage/update.sh"
    };
    let mut cases: Vec<(&str, Tweak)> = vec![
        (
            "version",
            Box::new(|s| {
                s.mo_extra =
                    "[ \"$1\" = --version ] && { echo 'Mole version 9.9.9'; exit 0; }".into()
            }),
        ),
        (
            "status_json",
            Box::new(|s| s.mo_extra = "[ \"$1\" = status ] && exit 1".into()),
        ),
        (
            "analyze_json",
            Box::new(|s| {
                s.mo_extra = "[ \"$1\" = analyze ] && { echo '{\"x\":1}'; exit 0; }".into()
            }),
        ),
        (
            "sudo_blocked",
            Box::new(|s| s.mo_extra = "sudo -n true 2>/dev/null".into()),
        ),
        (
            "update_guard",
            Box::new(move |s| {
                s.files
                    .insert(guard.into(), (b"# sin guarda\n".to_vec(), 0o755));
            }),
        ),
    ];
    if linux {
        cases.push((
            "sudo_blocked",
            Box::new(|s| {
                s.files.insert(
                    "lib/core/common.sh".into(),
                    (b"mole_sudo_ready() { sudo -n true; }\n".to_vec(), 0o644),
                );
            }),
        ));
    }
    for (step, tweak) in cases {
        let w = world(&format!("smoke-{step}"));
        let mut spec = Spec::new("0.9.0-cd1");
        tweak(&mut spec);
        let bad = package(w.t.path(), "bad", &spec, None);

        // Primera instalación.
        assert_eq!(smoke_step(update(&w.env, &bad).unwrap_err()), step);
        assert_eq!(
            snapshot(&w.env),
            "[] current=None previous=None staging=0",
            "{step}"
        );

        // Con algo instalado y un `previous`: nada se mueve.
        update(&w.env, &w.old).unwrap();
        update(&w.env, &w.new).unwrap();
        let before = snapshot(&w.env);
        assert_eq!(smoke_step(update(&w.env, &bad).unwrap_err()), step);
        assert_eq!(snapshot(&w.env), before, "{step}");
    }
}

#[test]
fn unsafe_archives_are_refused_and_write_nothing_outside_staging() {
    use tar::EntryType::{Char, Link, Regular, Symlink};
    let w = world("unsafe");
    let spec = Spec::new("0.9.0-cd1");
    let root = spec.root();
    let ok = |n: &str| format!("{root}/{n}");
    let raw_cases: Vec<(&str, Vec<u8>)> = vec![
        ("..", raw_tar(&[("../fuera", Regular, "", b"x")])),
        ("..", raw_tar(&[(&ok("../../fuera"), Regular, "", b"x")])),
        (
            "no permitida",
            raw_tar(&[("/tmp/crewdeck-fuera", Regular, "", b"x")]),
        ),
        (
            "solo se admiten",
            raw_tar(&[(&ok("enlace"), Symlink, "/etc/passwd", b"")]),
        ),
        (
            "solo se admiten",
            raw_tar(&[(&ok("duro"), Link, "mo", b"")]),
        ),
        ("solo se admiten", raw_tar(&[(&ok("dev"), Char, "", b"")])),
        ("fuera de", raw_tar(&[("otra-raiz/mo", Regular, "", b"x")])),
        ("no contiene la carpeta", raw_tar(&[])),
    ];
    let setuid = {
        let mut t = spec.tree();
        t.insert("mo".into(), (b"#!/bin/sh\n".to_vec(), 0o4755));
        targz(&root, &t)
    };
    let dup = raw_tar(&[(&ok("a"), Regular, "", b"1"), (&ok("a"), Regular, "", b"2")]);
    let mut cases: Vec<(&str, Vec<u8>)> = raw_cases;
    cases.push(("permisos", setuid));
    cases.push(("archivo", dup));
    cases.push(("archivo", b"esto no es un tar.gz".to_vec()));

    for (n, (needle, archive)) in cases.into_iter().enumerate() {
        let dir = w.t.path().join(format!("u{n}"));
        let mut manifest = write_package(&dir, &spec);
        std::fs::write(dir.join(spec.archive_name()), &archive).unwrap();
        manifest["archive"]["sha256"] = sha256_hex(&archive).into();
        manifest["archive"]["size"] = archive.len().into();
        write_manifest(&dir, &spec, &manifest);
        seal(&dir, None);
        let msg = integrity(update(&w.env, &dir).unwrap_err());
        assert!(msg.contains(needle), "caso {n}: {msg}");
        assert_eq!(
            snapshot(&w.env),
            "[] current=None previous=None staging=0",
            "caso {n}"
        );
    }
    for stray in ["fuera", "crewdeck-fuera"] {
        assert!(!w.t.path().join(stray).exists() && !w.t.path().join("datos").join(stray).exists());
        assert!(!Path::new("/tmp/crewdeck-fuera").exists());
    }
}

#[test]
fn archive_contents_must_match_the_manifest_file_by_file() {
    let w = world("content");
    let spec = Spec::new("0.9.0-cd1");
    let variants: Vec<(&str, Tweak)> = vec![
        (
            "sobran",
            Box::new(|s| {
                s.files.insert("extra".into(), (b"x".to_vec(), 0o644));
            }),
        ),
        (
            "no coincide",
            Box::new(|s| {
                s.files
                    .insert("LICENSE".into(), (b"otra\n".to_vec(), 0o644));
            }),
        ),
        (
            "permisos",
            Box::new(|s| {
                s.files
                    .insert("LICENSE".into(), (b"GPL-3.0 de prueba\n".to_vec(), 0o755));
            }),
        ),
        ("faltan", Box::new(|s| s.drop.push("LICENSE".into()))),
    ];
    for (needle, tweak) in variants {
        let dir = w.t.path().join(needle);
        let mut manifest = write_package(&dir, &spec);
        // El archivo sale de otra especificación; el manifiesto sigue siendo el original.
        let mut tampered = spec.clone();
        tweak(&mut tampered);
        let archive = targz(&spec.root(), &tampered.tree());
        std::fs::write(dir.join(spec.archive_name()), &archive).unwrap();
        manifest["archive"]["sha256"] = sha256_hex(&archive).into();
        manifest["archive"]["size"] = archive.len().into();
        write_manifest(&dir, &spec, &manifest);
        seal(&dir, None);
        assert!(
            integrity(update(&w.env, &dir).unwrap_err()).contains(needle),
            "{needle}"
        );
        assert_eq!(snapshot(&w.env), "[] current=None previous=None staging=0");
    }
}

#[test]
fn a_second_operation_is_busy_and_stale_staging_is_cleaned() {
    let w = world("busy");
    {
        let _held = Lock::acquire(&w.env).unwrap();
        assert!(matches!(update(&w.env, &w.old), Err(Error::CoreBusy)));
        assert!(matches!(rollback::rollback(&w.env), Err(Error::CoreBusy)));
    }
    std::fs::create_dir_all(w.env.staging().join("0.8.0-cd1-AbC123/out")).unwrap();
    std::fs::write(
        w.env.staging().join("0.8.0-cd1-AbC123/archive.tar.gz"),
        "a medias",
    )
    .unwrap();
    update(&w.env, &w.old).unwrap();
    assert_eq!(std::fs::read_dir(w.env.staging()).unwrap().count(), 0);
}

#[test]
fn reinstall_repairs_a_damaged_tree_and_the_shim_without_touching_previous() {
    let w = world("reinstall");
    update(&w.env, &w.old).unwrap();
    update(&w.env, &w.new).unwrap();

    // Sin `--reinstall` no se mira el árbol: ya está al día.
    let tree = w.env.tree("0.8.0-g5727040-cd1");
    std::fs::write(tree.join("LICENSE"), "estropeado\n").unwrap();
    std::fs::remove_file(nosudo::path(&w.env.datos)).unwrap();
    assert_eq!(
        update(&w.env, &w.new).unwrap().result,
        UpdateResult::AlreadyCurrent
    );

    let mut args = from(&w.new);
    args.reinstall = true;
    let u = install::update(&w.env, &cfg(), &args).unwrap();
    assert_eq!(u.result, UpdateResult::Reinstalled);
    assert_eq!(
        std::fs::read_to_string(tree.join("LICENSE")).unwrap(),
        "GPL-3.0 de prueba\n"
    );
    assert!(nosudo::is_intact(&w.env.datos));
    assert_eq!(link(&w.env, "previous").as_deref(), Some("mole-0.8.0-cd1"));
    assert_eq!(
        link(&w.env, "current").as_deref(),
        Some("mole-0.8.0-g5727040-cd1")
    );
    assert!(!w.env.staging().join("x").exists());
}

#[test]
fn a_failed_smoke_during_reinstall_leaves_the_live_tree_untouched() {
    let w = world("reinstall-smoke");
    update(&w.env, &w.old).unwrap();
    let live = w.env.tree("0.8.0-cd1");
    std::fs::write(live.join("LICENSE"), "estropeado\n").unwrap();
    let before = snapshot(&w.env);

    // Misma versión, pero su `mo status` llama a sudo: la prueba de humo falla. Además anota si
    // el árbol vivo seguía intacto mientras corría la prueba.
    let seen = w.t.path().join("seen");
    let mut spec = Spec::new("0.8.0-cd1");
    spec.mo_extra = format!(
        "[ \"$1\" = status ] && {{ grep -q estropeado {live}/LICENSE && touch {seen}; sudo -n true; }}",
        live = live.display(),
        seen = seen.display()
    );
    let bad = package(w.t.path(), "bad", &spec, None);
    let mut args = from(&bad);
    args.reinstall = true;
    assert!(install::update(&w.env, &cfg(), &args).is_err());
    assert!(seen.exists(), "el árbol vivo se apartó antes de la prueba");
    assert_eq!(snapshot(&w.env), before);
    assert_eq!(
        std::fs::read_to_string(live.join("LICENSE")).unwrap(),
        "estropeado\n"
    );
    assert!(!w.env.staging().join("x").exists());
}

#[test]
fn a_damaged_existing_tree_blocks_an_update_to_it_unless_reinstalling() {
    let w = world("damaged");
    update(&w.env, &w.old).unwrap();
    update(&w.env, &w.new).unwrap();
    // `previous` (la vieja) se estropea y luego se pide justo esa versión.
    std::fs::write(w.env.tree("0.8.0-cd1").join("LICENSE"), "estropeado\n").unwrap();
    let before = snapshot(&w.env);
    let mut args = from(&w.old);
    args.version = Some("0.8.0-cd1".into());
    assert!(matches!(
        install::update(&w.env, &cfg(), &args),
        Err(Error::CoreIntegrityFailed(_))
    ));
    assert_eq!(snapshot(&w.env), before);
    args.reinstall = true;
    let u = install::update(&w.env, &cfg(), &args).unwrap();
    assert_eq!(u.to.version, "0.8.0-cd1");
    assert_eq!(link(&w.env, "current").as_deref(), Some("mole-0.8.0-cd1"));
    assert_eq!(
        link(&w.env, "previous").as_deref(),
        Some("mole-0.8.0-g5727040-cd1")
    );
}

#[test]
fn an_unreadable_current_manifest_does_not_block_a_repair() {
    let w = world("brokenmeta");
    update(&w.env, &w.old).unwrap();
    std::fs::write(w.env.tree("0.8.0-cd1").join(pkg::INSTALLED_FILE), "{").unwrap();
    assert!(matches!(
        pkg::installed_in(&w.env),
        Err(Error::CoreIntegrityFailed(_))
    ));
    let mut args = from(&w.old);
    args.reinstall = true;
    assert!(install::update(&w.env, &cfg(), &args).is_ok());
    assert!(pkg::installed_in(&w.env).unwrap().is_some());
}

#[test]
fn rollback_swaps_current_and_previous_after_verifying_them() {
    let w = world("rollback");
    assert!(matches!(
        rollback::rollback(&w.env),
        Err(Error::CoreNoPrevious)
    ));
    update(&w.env, &w.old).unwrap();
    assert!(matches!(
        rollback::rollback(&w.env),
        Err(Error::CoreNoPrevious)
    ));
    update(&w.env, &w.new).unwrap();

    let r = rollback::rollback(&w.env).unwrap();
    assert_eq!(
        (r.from.version.as_str(), r.to.version.as_str()),
        ("0.8.0-g5727040-cd1", "0.8.0-cd1")
    );
    assert_eq!(link(&w.env, "current").as_deref(), Some("mole-0.8.0-cd1"));
    assert_eq!(
        link(&w.env, "previous").as_deref(),
        Some("mole-0.8.0-g5727040-cd1")
    );
    let r = rollback::rollback(&w.env).unwrap();
    assert_eq!(r.to.version, "0.8.0-g5727040-cd1");
    assert_eq!(link(&w.env, "previous").as_deref(), Some("mole-0.8.0-cd1"));

    // `previous` alterado: nada cambia.
    std::fs::write(w.env.tree("0.8.0-cd1").join("LICENSE"), "estropeado\n").unwrap();
    let before = snapshot(&w.env);
    assert!(integrity(rollback::rollback(&w.env).unwrap_err()).contains("LICENSE"));
    assert_eq!(snapshot(&w.env), before);
}

#[test]
fn rollback_runs_the_smoke_test_and_the_compatibility_check_on_previous() {
    let w = world("rollback2");
    update(&w.env, &w.old).unwrap();
    update(&w.env, &w.new).unwrap();
    let before = snapshot(&w.env);

    // Un `mo` roto con hashes coherentes: se reescribe el manifiesto instalado.
    let tree = w.env.tree("0.8.0-cd1");
    let mut meta: pkg::InstalledMeta =
        serde_json::from_slice(&std::fs::read(tree.join(pkg::INSTALLED_FILE)).unwrap()).unwrap();
    let broken = b"#!/bin/sh\nexit 1\n";
    std::fs::write(tree.join("mo"), broken).unwrap();
    for f in meta.manifest.files.iter_mut().filter(|f| f.path == "mo") {
        f.sha256 = sha256_hex(broken);
    }
    pkg::write_meta(&tree, &meta).unwrap();
    assert!(matches!(
        rollback::rollback(&w.env),
        Err(Error::CoreSmokeFailed { .. })
    ));
    assert_eq!(snapshot(&w.env), before);

    meta.manifest.min_crewdeck = "99.0.0".into();
    pkg::write_meta(&tree, &meta).unwrap();
    assert!(matches!(
        rollback::rollback(&w.env),
        Err(Error::CoreIncompatible(_))
    ));
    assert_eq!(snapshot(&w.env), before);
}

#[test]
fn status_reads_local_state_and_asks_the_origin_for_the_newest() {
    let w = world("status");
    // Sin nada instalado ni origen: se informa y sale bien.
    let s = status::status(&w.env, &cfg(), &CoreArgs::default()).unwrap();
    assert!(s.installed.is_none() && s.previous.is_none() && s.source.is_none());
    assert!(!s.available.checked);

    update(&w.env, &w.old).unwrap();
    let s = status::status(&w.env, &cfg(), &from(&w.new)).unwrap();
    assert_eq!(s.installed.as_ref().unwrap().version, "0.8.0-cd1");
    assert_eq!(s.source.as_ref().unwrap().kind, "folder");
    assert_eq!(s.source.as_ref().unwrap().from, "flag");
    assert_eq!(
        (
            s.available.checked,
            s.available.version.as_deref(),
            s.available.newer,
            s.available.compatible
        ),
        (true, Some("0.8.0-g5727040-cd1"), Some(true), Some(true))
    );
    // El mismo paquete: no es más nuevo. `--offline`: no se consulta.
    let s = status::status(&w.env, &cfg(), &from(&w.old)).unwrap();
    assert_eq!(s.available.newer, Some(false));
    let mut args = from(&w.new);
    args.offline = true;
    let s = status::status(&w.env, &cfg(), &args).unwrap();
    assert!(!s.available.checked && s.available.version.is_none() && s.source.is_some());

    // Origen caído o mal escrito: `status` sale bien y lo cuenta.
    let s = status::status(&w.env, &cfg(), &from(&w.t.path().join("no-existe"))).unwrap();
    assert_eq!(
        (s.available.checked, s.available.error.as_deref()),
        (true, Some("core_source_unavailable"))
    );
    let bad = CoreArgs {
        from: Some("http://ejemplo.org/core/".into()),
        ..CoreArgs::default()
    };
    let s = status::status(&w.env, &cfg(), &bad).unwrap();
    assert_eq!(
        s.available.error.as_deref(),
        Some("core_source_unavailable")
    );

    // Una versión nueva incompatible se ve como tal.
    let mut spec = Spec::new("0.9.0-cd1");
    spec.schema_min = 2;
    let future = package(w.t.path(), "future", &spec, None);
    let s = status::status(&w.env, &cfg(), &from(&future)).unwrap();
    assert_eq!(
        (s.available.newer, s.available.compatible),
        (Some(true), Some(false))
    );
}

#[test]
fn status_reports_previous_and_works_over_http_with_two_requests_at_most() {
    let w = world("status-http");
    update(&w.env, &w.old).unwrap();
    update(&w.env, &w.new).unwrap();
    let srv = serve_dir(&w.new);
    let args = CoreArgs {
        from: Some(format!("{}/", srv.url())),
        ..CoreArgs::default()
    };
    let s = status::status(&w.env, &cfg(), &args).unwrap();
    assert_eq!(s.previous.as_ref().unwrap().version, "0.8.0-cd1");
    assert_eq!(s.available.newer, Some(false));
    assert_eq!(srv.paths().len(), 2, "{:?}", srv.paths());
}

#[test]
fn update_over_http_installs_like_over_a_folder() {
    let w = world("http");
    let srv = serve_dir(&w.old);
    let args = CoreArgs {
        from: Some(format!("{}/", srv.url())),
        ..CoreArgs::default()
    };
    let u = install::update(&w.env, &cfg(), &args).unwrap();
    assert_eq!(u.to.version, "0.8.0-cd1");
    assert!(srv.paths().contains(&"/SHA256SUMS".to_string()));
    assert!(srv.auth_headers().iter().all(Option::is_none));
    assert_eq!(
        pkg::installed_in(&w.env).unwrap().unwrap().version,
        "0.8.0-cd1"
    );
}

#[test]
fn without_any_origin_update_says_so() {
    let w = world("noorigin");
    let e = install::update(&w.env, &cfg(), &CoreArgs::default()).unwrap_err();
    assert!(matches!(e, Error::CoreSourceUnavailable(m) if m.contains("no hay origen")));
    // `core_source` de la configuración cuenta.
    let mut c = cfg();
    c.core_source = Some(w.old.to_str().unwrap().into());
    assert!(install::update(&w.env, &c, &CoreArgs::default()).is_ok());
}
