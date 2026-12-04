//! `crewdeck doctor` (12.9) sobre árboles reales instalados con `core update` desde paquetes de
//! prueba (`mo` es un script `sh`). El escenario 9 de Docker repite lo esencial con el Mole real.

#[path = "fixtures/pkg/support.rs"]
mod support;

use crewdeck_core::backend::nosudo;
use crewdeck_core::config::Config;
use crewdeck_core::contract::{Check, CheckStatus, DoctorReport};
use crewdeck_core::doctor;
use crewdeck_core::error::Error;
use crewdeck_core::pkg::{install, CoreArgs, Env};
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use support::*;

/// Los `id` de 12.9, en el orden de la tabla.
const IDS: [&str; 18] = [
    "crewdeck_version",
    "config",
    "data_dir",
    "mole_located",
    "core_manifest",
    "core_integrity",
    "core_patches",
    "core_compat",
    "core_signature",
    "core_previous",
    "nosudo_shim",
    "nosudo_probe",
    "mo_update_guard",
    "status_contract",
    "system_deps",
    "full_disk_access",
    "github_token",
    "core_update_available",
];

fn install_from(env: &Env, dir: &Path) {
    let args = CoreArgs {
        from: Some(dir.to_str().unwrap().to_string()),
        ..CoreArgs::default()
    };
    install::update(env, &cfg(), &args).unwrap();
}

fn run(env: &Env, online: bool, from: Option<&Path>) -> DoctorReport {
    doctor::run_with(env, &cfg(), online, from.map(|p| p.to_str().unwrap())).unwrap()
}

fn get<'a>(r: &'a DoctorReport, id: &str) -> &'a Check {
    r.checks
        .iter()
        .find(|c| c.id == id)
        .unwrap_or_else(|| panic!("falta la comprobación {id}"))
}

fn status(r: &DoctorReport, id: &str) -> CheckStatus {
    get(r, id).status
}

/// Todas las del paquete en `ok` salvo `core_signature` (sin clave, `unsigned`).
fn assert_healthy(r: &DoctorReport) {
    for id in [
        "crewdeck_version",
        "config",
        "mole_located",
        "core_manifest",
        "core_integrity",
        "core_patches",
        "core_compat",
        "core_previous",
        "nosudo_shim",
        "nosudo_probe",
        "mo_update_guard",
        "status_contract",
    ] {
        assert_eq!(status(r, id), CheckStatus::Ok, "{id}: {:?}", get(r, id));
    }
    assert_eq!(status(r, "core_signature"), CheckStatus::Warn);
    assert_eq!(status(r, "core_update_available"), CheckStatus::Skipped);
}

struct World {
    t: crewdeck_core::pkg::util::TempDir,
    env: Env,
    old: std::path::PathBuf,
    new: std::path::PathBuf,
}

fn world(tag: &str) -> World {
    let t = tmp(tag);
    let env = env_in(t.path());
    let old = package(t.path(), "old", &Spec::new("0.8.0-cd1"), None);
    let new = package(t.path(), "new", &Spec::new("0.8.0-g5727040-cd1"), None);
    World { t, env, old, new }
}

#[test]
fn the_report_has_every_check_of_12_9_in_order() {
    let w = world("ids");
    install_from(&w.env, &w.old);
    let r = run(&w.env, false, None);
    let ids: Vec<&str> = r.checks.iter().map(|c| c.id.as_str()).collect();
    assert_eq!(ids, IDS);
    let s = &r.summary;
    assert_eq!(
        (s.ok + s.warn + s.error + s.skipped) as usize,
        IDS.len(),
        "{s:?}"
    );
}

#[test]
fn a_healthy_install_has_no_errors_and_only_the_unsigned_warning() {
    let w = world("healthy");
    install_from(&w.env, &w.old);
    let r = run(&w.env, false, None);
    assert_healthy(&r);
    assert!(get(&r, "core_integrity")
        .detail
        .as_deref()
        .unwrap()
        .contains("ficheros verificados"));
    assert_eq!(status(&r, "core_previous"), CheckStatus::Ok);
    assert_eq!(status(&r, "data_dir"), CheckStatus::Ok);
    assert_eq!(status(&r, "github_token"), CheckStatus::Skipped);
}

#[test]
fn a_signed_install_has_a_verified_signature() {
    let t = tmp("signed");
    let mut env = env_in(t.path());
    let k = key("test");
    env.pubkey = Some(k.line.clone());
    let dir = package(t.path(), "signed", &Spec::new("0.8.0-cd1"), Some(&k));
    install_from(&env, &dir);
    assert_eq!(
        status(&run(&env, false, None), "core_signature"),
        CheckStatus::Ok
    );
}

#[test]
fn nothing_installed_is_an_error_with_the_install_hint() {
    let t = tmp("empty");
    let env = env_in(t.path());
    let r = run(&env, false, None);
    assert_eq!(status(&r, "mole_located"), CheckStatus::Error);
    assert_eq!(status(&r, "core_manifest"), CheckStatus::Error);
    assert!(get(&r, "core_manifest")
        .hint
        .as_deref()
        .unwrap()
        .contains("core update"));
    assert_eq!(status(&r, "core_integrity"), CheckStatus::Skipped);
    assert_eq!(status(&r, "nosudo_shim"), CheckStatus::Error);
    assert_eq!(status(&r, "nosudo_probe"), CheckStatus::Skipped);
    assert_eq!(doctor::exit_code(&r), 9);
    // Solo lectura: ni siquiera crea <datos>.
    assert!(!env.datos.exists());
}

#[test]
fn a_modified_file_is_a_core_integrity_error_and_nothing_else_breaks() {
    let w = world("modified");
    install_from(&w.env, &w.old);
    let file = w.env.tree("0.8.0-cd1").join("LICENSE");
    std::fs::write(&file, "cambiado\n").unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "core_integrity"), CheckStatus::Error);
    assert!(get(&r, "core_integrity")
        .detail
        .as_deref()
        .unwrap()
        .contains("LICENSE"));
    assert_eq!(
        get(&r, "core_integrity").hint.as_deref(),
        Some("crewdeck core update --reinstall")
    );
    // Regla 5: un árbol que no verifica no se ejecuta, así que `core_manifest` tampoco pasa.
    assert_eq!(status(&r, "core_manifest"), CheckStatus::Error);
    assert_eq!(doctor::exit_code(&r), 9);

    // Un fichero de más también cuenta.
    std::fs::write(&file, "GPL-3.0 de prueba\n").unwrap();
    assert_eq!(
        status(&run(&w.env, false, None), "core_integrity"),
        CheckStatus::Ok
    );
    std::fs::write(w.env.tree("0.8.0-cd1").join("intruso"), "x").unwrap();
    assert_eq!(
        status(&run(&w.env, false, None), "core_integrity"),
        CheckStatus::Error
    );
}

#[test]
fn a_missing_or_altered_nosudo_shim_is_an_error() {
    let w = world("shim");
    install_from(&w.env, &w.old);
    std::fs::remove_file(nosudo::path(&w.env.datos)).unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "nosudo_shim"), CheckStatus::Error);
    assert!(get(&r, "nosudo_shim")
        .hint
        .as_deref()
        .unwrap()
        .contains("--reinstall"));
    // Doctor no repara.
    assert!(!nosudo::path(&w.env.datos).exists());
    assert_eq!(doctor::exit_code(&r), 9);

    nosudo::ensure(&w.env.datos).unwrap();
    std::fs::write(
        nosudo::path(&w.env.datos),
        "#!/bin/sh\nexec /usr/bin/sudo \"$@\"\n",
    )
    .unwrap();
    std::fs::set_permissions(
        nosudo::path(&w.env.datos),
        std::fs::Permissions::from_mode(0o755),
    )
    .unwrap();
    assert_eq!(
        status(&run(&w.env, false, None), "nosudo_shim"),
        CheckStatus::Error
    );
}

#[test]
fn a_mole_that_calls_sudo_fails_the_probe() {
    let w = world("probe");
    install_from(&w.env, &w.old);
    // Se rehace el árbol con un `mo` que llama a sudo y el manifiesto coherente.
    let mut spec = Spec::new("0.9.0-cd1");
    spec.mo_extra = "[ \"$1\" = status ] && sudo -n true".to_string();
    let bad = package(w.t.path(), "bad", &spec, None);
    let args = CoreArgs {
        from: Some(bad.to_str().unwrap().to_string()),
        ..CoreArgs::default()
    };
    assert!(install::update(&w.env, &cfg(), &args).is_err());
    // Y con el árbol ya instalado alterado a mano (hash roto y sudo): no se ejecuta (regla 5).
    let mo = w.env.tree("0.8.0-cd1").join("mo");
    let text = std::fs::read_to_string(&mo)
        .unwrap()
        .replace("case ", "sudo -n true\ncase ");
    std::fs::write(&mo, text).unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "nosudo_probe"), CheckStatus::Skipped);
    assert_eq!(status(&r, "core_integrity"), CheckStatus::Error);
}

#[test]
fn the_update_guard_is_checked_in_the_installed_tree() {
    let w = world("guard");
    install_from(&w.env, &w.old);
    let linux = w.env.platform.os == "linux";
    let guard = w.env.tree("0.8.0-cd1").join(if linux {
        "bin/update.sh"
    } else {
        "lib/manage/update.sh"
    });
    std::fs::write(&guard, "# sin guarda\n").unwrap();
    let r = run(&w.env, false, None);
    // Regla 5: la guarda se edita sin tocar el manifiesto, así que el árbol no verifica y no se ejecuta.
    assert_eq!(status(&r, "core_integrity"), CheckStatus::Error);
    assert_eq!(status(&r, "mo_update_guard"), CheckStatus::Skipped);
}

#[test]
fn a_patch_or_compat_problem_in_the_installed_manifest_is_reported() {
    let w = world("compat");
    install_from(&w.env, &w.old);
    let file = w
        .env
        .tree("0.8.0-cd1")
        .join(crewdeck_core::pkg::INSTALLED_FILE);
    let mut v: serde_json::Value = serde_json::from_slice(&std::fs::read(&file).unwrap()).unwrap();
    v["manifest"]["min_crewdeck"] = "99.0.0".into();
    v["manifest"]["patches"] = serde_json::json!([]);
    std::fs::write(&file, serde_json::to_vec(&v).unwrap()).unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "core_compat"), CheckStatus::Error);
    assert!(get(&r, "core_compat")
        .detail
        .as_deref()
        .unwrap()
        .contains("actualiza crewdeck"));
    assert_eq!(status(&r, "core_patches"), CheckStatus::Error);
}

#[test]
fn previous_is_ok_when_absent_and_a_warning_when_broken() {
    let w = world("previous");
    install_from(&w.env, &w.old);
    install_from(&w.env, &w.new);
    let r = run(&w.env, false, None);
    assert_healthy(&r);
    assert!(get(&r, "core_previous")
        .detail
        .as_deref()
        .unwrap()
        .contains("0.8.0-cd1"));

    std::fs::write(w.env.tree("0.8.0-cd1").join("LICENSE"), "roto\n").unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "core_previous"), CheckStatus::Warn);
    assert_eq!(status(&r, "core_integrity"), CheckStatus::Ok);
    assert_eq!(doctor::exit_code(&r), 8);
}

#[test]
fn data_dir_flags_leftovers_open_permissions_and_foreign_files() {
    let w = world("datadir");
    install_from(&w.env, &w.old);
    std::fs::create_dir_all(w.env.staging().join("0.9.0-cd1-abc")).unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "data_dir"), CheckStatus::Warn);
    assert!(get(&r, "data_dir")
        .detail
        .as_deref()
        .unwrap()
        .contains(".staging"));
    std::fs::remove_dir_all(w.env.staging().join("0.9.0-cd1-abc")).unwrap();
    assert_eq!(
        status(&run(&w.env, false, None), "data_dir"),
        CheckStatus::Ok
    );

    std::fs::set_permissions(&w.env.datos, std::fs::Permissions::from_mode(0o777)).unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "data_dir"), CheckStatus::Error);
    assert!(get(&r, "data_dir")
        .hint
        .as_deref()
        .unwrap()
        .contains("chmod go-w"));
    std::fs::set_permissions(&w.env.datos, std::fs::Permissions::from_mode(0o755)).unwrap();

    // Un fichero que no es del usuario (p. ej. de un `sudo` pasado), simulado con otro euid.
    let mut env = w.env.clone();
    env.euid += 1;
    assert_eq!(
        status(&run(&env, false, None), "data_dir"),
        CheckStatus::Error
    );
}

#[test]
fn an_external_mole_skips_the_package_checks_with_a_warning() {
    let w = world("external");
    install_from(&w.env, &w.old);
    let mut env = w.env.clone();
    env.mole_env = Some(w.env.tree("0.8.0-cd1").join("mo").into_os_string());
    // Dentro de <datos>: sigue siendo el paquete.
    assert_eq!(
        status(&run(&env, false, None), "core_integrity"),
        CheckStatus::Ok
    );

    let ext = tmp("external-mo");
    std::fs::write(ext.path().join("mo"), "#!/bin/sh\nexit 0\n").unwrap();
    std::fs::set_permissions(
        ext.path().join("mo"),
        std::fs::Permissions::from_mode(0o755),
    )
    .unwrap();
    env.mole_env = Some(ext.path().join("mo").into_os_string());
    let r = run(&env, false, None);
    assert_eq!(status(&r, "mole_located"), CheckStatus::Warn);
    for id in [
        "core_manifest",
        "core_integrity",
        "core_patches",
        "core_compat",
        "core_signature",
        "core_previous",
        "nosudo_probe",
        "mo_update_guard",
    ] {
        assert_eq!(status(&r, id), CheckStatus::Skipped, "{id}");
    }
}

#[test]
fn a_mole_in_another_tree_inside_datos_is_never_executed() {
    let w = world("othertree");
    install_from(&w.env, &w.old);
    // Un `mo` dentro de <datos> pero fuera de `current`: dejaría una marca si se ejecutase.
    let other = w.env.datos.join("mole-other");
    std::fs::create_dir_all(&other).unwrap();
    let mark = other.join("ran");
    let mo = other.join("mo");
    std::fs::write(
        &mo,
        format!("#!/bin/sh\ntouch '{}'\nexit 0\n", mark.display()),
    )
    .unwrap();
    std::fs::set_permissions(&mo, std::fs::Permissions::from_mode(0o755)).unwrap();
    let mut env = w.env.clone();
    env.mole_env = Some(mo.into_os_string());
    let r = run(&env, false, None);
    assert!(!mark.exists(), "doctor ejecutó un `mo` que no es `current`");
    assert_eq!(status(&r, "mole_located"), CheckStatus::Warn);
    assert_eq!(status(&r, "status_contract"), CheckStatus::Skipped);
}

#[test]
fn a_tree_that_passes_integrity_but_lacks_the_update_guard_is_an_error() {
    // Árbol íntegro (el manifiesto instalado acepta el fichero cambiado): solo la guarda lo delata.
    let w = world("guard-intact");
    install_from(&w.env, &w.old);
    let linux = w.env.platform.os == "linux";
    let rel = if linux {
        "bin/update.sh"
    } else {
        "lib/manage/update.sh"
    };
    let tree = w.env.tree("0.8.0-cd1");
    let body = b"# sin guarda\n";
    std::fs::write(tree.join(rel), body).unwrap();
    let file = tree.join(crewdeck_core::pkg::INSTALLED_FILE);
    let mut v: serde_json::Value = serde_json::from_slice(&std::fs::read(&file).unwrap()).unwrap();
    for f in v["manifest"]["files"].as_array_mut().unwrap() {
        if f["path"] == rel {
            f["sha256"] = crewdeck_core::pkg::util::sha256_hex(body).into();
        }
    }
    std::fs::write(&file, serde_json::to_vec(&v).unwrap()).unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "core_integrity"), CheckStatus::Ok);
    assert_eq!(status(&r, "mo_update_guard"), CheckStatus::Error);
}

#[test]
fn online_compares_with_the_origin_and_offline_never_asks() {
    let w = world("online");
    install_from(&w.env, &w.old);
    let r = run(&w.env, true, Some(&w.new));
    assert_eq!(status(&r, "core_update_available"), CheckStatus::Warn);
    assert!(get(&r, "core_update_available")
        .detail
        .as_deref()
        .unwrap()
        .contains("0.8.0-g5727040-cd1"));
    assert_eq!(doctor::exit_code(&r), 8);

    // Sin --online ni se mira el origen.
    assert_eq!(
        status(&run(&w.env, false, Some(&w.new)), "core_update_available"),
        CheckStatus::Skipped
    );
    // Al día.
    assert_eq!(
        status(&run(&w.env, true, Some(&w.old)), "core_update_available"),
        CheckStatus::Ok
    );
    // Origen roto y sin origen: aviso, no error.
    let nope = w.t.path().join("no-existe");
    assert_eq!(
        status(&run(&w.env, true, Some(&nope)), "core_update_available"),
        CheckStatus::Warn
    );
    assert_eq!(
        status(&run(&w.env, true, None), "core_update_available"),
        CheckStatus::Warn
    );
}

#[test]
fn the_github_token_is_reported_by_origin_and_permissions_never_by_value() {
    let w = world("token");
    install_from(&w.env, &w.old);
    let mut env = w.env.clone();
    env.token_env = Some("ghp_valor_secreto_de_prueba".into());
    let r = run(&env, false, None);
    assert_eq!(status(&r, "github_token"), CheckStatus::Ok);
    assert!(get(&r, "github_token")
        .detail
        .as_deref()
        .unwrap()
        .contains("CREWDECK_GITHUB_TOKEN"));

    env.token_env = None;
    let file = crewdeck_core::pkg::source::token_path(&env).unwrap();
    std::fs::create_dir_all(file.parent().unwrap()).unwrap();
    std::fs::write(&file, "ghp_valor_secreto_de_prueba\n").unwrap();
    std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o600)).unwrap();
    assert_eq!(
        status(&run(&env, false, None), "github_token"),
        CheckStatus::Ok
    );
    std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o644)).unwrap();
    let r = run(&env, false, None);
    assert_eq!(status(&r, "github_token"), CheckStatus::Error);
    assert_eq!(doctor::exit_code(&r), 9);
    let all = serde_json::to_string(&r).unwrap();
    assert!(!all.contains("ghp_valor_secreto_de_prueba"), "{all}");
}

#[test]
fn an_invalid_config_is_an_error_check_and_the_rest_still_runs() {
    let w = world("badconfig");
    install_from(&w.env, &w.old);
    let loaded: Result<Config, Error> = Err(Error::Usage("`profile` no es válido".to_string()));
    // `run_loaded` usa el entorno del proceso; aquí solo se comprueba su contrato con la
    // forma del informe (el escenario 9 de Docker lo cubre de punta a punta).
    let r = doctor::run_loaded(loaded, false, None).unwrap();
    assert_eq!(r.checks[1].id, "config");
    assert_eq!(r.checks[1].status, CheckStatus::Error);
    assert_eq!(r.checks.iter().filter(|c| c.id == "config").count(), 1);
    assert_eq!(r.checks.len(), IDS.len());
    assert_eq!(doctor::exit_code(&r), 9);
}

#[test]
fn exit_codes_follow_12_9() {
    let w = world("codes");
    install_from(&w.env, &w.old);
    let r = run(&w.env, false, None);
    // Una instalación sana pero `unsigned` es un aviso (8) siempre que system_deps no falle.
    let deps = status(&r, "system_deps");
    assert_eq!(
        doctor::exit_code(&r),
        if deps == CheckStatus::Error { 9 } else { 8 }
    );
}

#[test]
fn a_tampered_tree_is_never_executed_by_doctor() {
    let w = world("noexec");
    install_from(&w.env, &w.old);
    let mark = w.t.path().join("executed");
    let mo = w.env.tree("0.8.0-cd1").join("mo");
    let text = std::fs::read_to_string(&mo)
        .unwrap()
        .replace("case ", &format!("touch {}\ncase ", mark.display()));
    std::fs::write(&mo, text).unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "core_integrity"), CheckStatus::Error);
    assert!(!mark.exists(), "doctor ejecutó un `mo` sin verificar");
    for id in [
        "core_manifest",
        "nosudo_probe",
        "mo_update_guard",
        "status_contract",
    ] {
        assert_ne!(status(&r, id), CheckStatus::Ok, "{id}");
    }
}

#[test]
fn status_contract_is_skipped_without_an_intact_nosudo_shim() {
    let w = world("status-shim");
    install_from(&w.env, &w.old);
    std::fs::remove_file(nosudo::path(&w.env.datos)).unwrap();
    let r = run(&w.env, false, None);
    assert_eq!(status(&r, "nosudo_shim"), CheckStatus::Error);
    assert_eq!(status(&r, "status_contract"), CheckStatus::Skipped);
}
