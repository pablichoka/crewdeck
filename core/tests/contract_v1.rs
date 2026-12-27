use crewdeck_core::config::{Config, Profile};
use crewdeck_core::contract::*;
use crewdeck_core::error::{refuse_root_for, Error};
use serde_json::{json, Value};

fn linux_status() -> Status {
    Status {
        host: "b406f696b043".into(),
        platform: Some("debian 12.15".into()),
        collected_at: Some("2026-12-02T09:13:42.376288459Z".into()),
        uptime_seconds: 6995,
        procs: Some(8),
        hardware: Hardware {
            model: None,
            cpu_model: None,
            total_ram: Some("11.7 GB".into()),
            disk_size: Some("910.7 GB".into()),
            os_version: Some("Debian GNU/Linux 12 (bookworm), kernel 6.10.14-linuxkit".into()),
            refresh_rate: None,
        },
        health_score: Some(97),
        health_score_msg: Some("Excellent".into()),
        cpu: Cpu {
            usage_percent: 4.924351715057447,
            logical_cpus: 4,
            core_count: Some(4),
            load1: Some(4.8),
            load5: Some(5.29),
            load15: Some(4.66),
            freq_avg_mhz: None,
            freq_max_mhz: None,
        },
        gpu: vec![],
        memory: Memory {
            total_bytes: 12530401280,
            used_bytes: 1289687040,
            available_bytes: Some(11240714240),
            swap_total_bytes: Some(1073737728),
            swap_used_bytes: Some(6864896),
            pressure: Some("normal".into()),
        },
        disks: vec![Disk {
            mount: "/etc/resolv.conf".into(),
            device: Some("/dev/vda1".into()),
            total_bytes: 977896124416,
            free_bytes: 858850787328,
            purgeable_bytes: None,
            fstype: Some("ext4".into()),
            external: Some(false),
        }],
        temperature_c: None,
        batteries: None,
        top_processes: vec![Process {
            pid: 5767,
            name: "status-go".into(),
            cpu_percent: 7.692307692301234,
            memory_bytes: Some(7446528),
        }],
        peripherals: Some(vec![]),
        top_apps: Some(vec![TopApp {
            name: "status-go".into(),
            id: None,
            kind: "process".into(),
            pid: Some(5767),
            processes: 1,
            cpu_percent: 7.692307692301234,
            memory_bytes: Some(7446528),
        }]),
        restart_reason: None,
        bluetooth: None,
    }
}

#[test]
fn status_example_equals_fixture() {
    let fixture: Value =
        serde_json::from_str(include_str!("fixtures/status_linux_example.json")).unwrap();
    assert_eq!(serde_json::to_value(linux_status()).unwrap(), fixture);
    let back: Status = serde_json::from_value(fixture).unwrap();
    assert_eq!(back, linux_status());
}

#[test]
fn schema_version_line_is_greppable() {
    let src = include_str!("../src/contract.rs");
    assert!(src
        .lines()
        .any(|l| l == "pub const SCHEMA_VERSION: u32 = 1;"));
}

#[test]
fn ok_envelope_carries_kind_and_data() {
    let env =
        Envelope::ok("status", linux_status()).with_backend(Some(Os::Linux), BackendKind::Mole);
    let v = serde_json::to_value(env).unwrap();
    assert_eq!(v["schema_version"], 1);
    assert_eq!(v["kind"], "status");
    assert_eq!(v["os"], "linux");
    assert_eq!(v["backend"], "mole");
    assert!(v.get("error").is_none());
}

#[test]
fn error_envelope_is_snake_case() {
    let v = serde_json::to_value(Envelope::failure(
        Error::UnsupportedOnPlatform("x".into()).body(),
    ))
    .unwrap();
    assert_eq!(
        v,
        json!({"schema_version":1,"kind":"error","error":{"kind":"unsupported_on_platform","message":"x"}})
    );
}

#[test]
fn item_status_values() {
    let all = [
        ItemStatus::Pending,
        ItemStatus::Done,
        ItemStatus::Skipped,
        ItemStatus::Failed,
    ];
    assert_eq!(
        serde_json::to_value(all).unwrap(),
        json!(["pending", "done", "skipped", "failed"])
    );
}

#[test]
fn every_error_variant_has_its_kind_and_exit_code() {
    let s = || "x".to_string();
    let table: Vec<(Error, &str, i32)> = vec![
        (Error::Internal(s()), "internal", 1),
        (Error::BackendFailed(s()), "backend_failed", 1),
        (Error::Usage(s()), "usage", 2),
        (Error::RunAsRoot, "run_as_root", 2),
        (Error::NeedsPrivileges(s()), "needs_privileges", 3),
        (
            Error::UnsupportedOnPlatform(s()),
            "unsupported_on_platform",
            4,
        ),
        (Error::NotImplemented(s()), "not_implemented", 4),
        (Error::BackendUnavailable(s()), "backend_unavailable", 5),
        (Error::CoreIntegrityFailed(s()), "core_integrity_failed", 6),
        (Error::CoreIncompatible(s()), "core_incompatible", 6),
        (
            Error::CoreSmokeFailed {
                step: s(),
                detail: s(),
            },
            "core_smoke_failed",
            6,
        ),
        (
            Error::CoreSourceUnavailable(s()),
            "core_source_unavailable",
            7,
        ),
        (Error::CorePackageNotFound(s()), "core_package_not_found", 7),
        (Error::CoreNoPrevious, "core_no_previous", 7),
        (Error::CoreBusy, "core_busy", 7),
        (
            Error::CoreCredentialsInvalid(s()),
            "core_credentials_invalid",
            7,
        ),
    ];
    for (e, kind, code) in table {
        assert_eq!((e.kind(), e.exit_code()), (kind, code), "{e:?}");
        assert_eq!(e.body().kind, kind);
    }
}

#[test]
fn codes_8_and_9_belong_to_doctor_only() {
    let ok = |s| Check {
        id: "x".into(),
        status: s,
        detail: None,
        hint: None,
    };
    let code = |v| crewdeck_core::doctor::exit_code(&DoctorReport::from_checks(v));
    assert_eq!(code(vec![ok(CheckStatus::Ok), ok(CheckStatus::Skipped)]), 0);
    assert_eq!(code(vec![ok(CheckStatus::Ok), ok(CheckStatus::Warn)]), 8);
    assert_eq!(code(vec![ok(CheckStatus::Warn), ok(CheckStatus::Error)]), 9);
}

#[test]
fn root_is_refused() {
    assert_eq!(refuse_root_for(0), Err(Error::RunAsRoot));
    assert_eq!(refuse_root_for(501), Ok(()));
}

/// `Env` hermético: `<datos>` y `HOME` en un directorio vacío, sin variables ni claves embebidas.
fn empty_env(tag: &str) -> crewdeck_core::pkg::Env {
    let home = std::env::temp_dir().join(format!("crewdeck-contract-{}-{tag}", std::process::id()));
    let _ = std::fs::remove_dir_all(&home);
    std::fs::create_dir_all(&home).unwrap();
    crewdeck_core::pkg::Env {
        datos: home.join("data"),
        home: Some(home),
        platform: Platform::current(),
        euid: 1000,
        github_api: None,
        token_env: None,
        mole_env: None,
        pubkey: None,
        default_source: None,
    }
}

#[test]
fn core_and_doctor_are_implemented_and_hermetic() {
    use crewdeck_core::pkg::{self, CoreArgs};
    let env = empty_env("core");
    let cfg = Config {
        mole_path: Some("/nonexistent/mo".into()),
        ..Config::default()
    };
    let args = CoreArgs::default();

    let status = pkg::status::status(&env, &cfg, &args).unwrap();
    assert!(status.installed.is_none() && status.previous.is_none());
    assert!(!status.available.checked);

    let from = CoreArgs {
        from: Some("/nonexistent/origin".into()),
        ..CoreArgs::default()
    };
    let err = pkg::install::update(&env, &cfg, &from).unwrap_err();
    assert_eq!(
        (err.kind(), err.exit_code()),
        ("core_source_unavailable", 7)
    );
    let err = pkg::install::update(&env, &cfg, &args).unwrap_err();
    assert_eq!(err.kind(), "core_source_unavailable");

    let err = pkg::rollback::rollback(&env).unwrap_err();
    assert_eq!((err.kind(), err.exit_code()), ("core_no_previous", 7));

    let report = crewdeck_core::doctor::run_with(&env, &cfg, false, None).unwrap();
    let status_of = |id: &str| report.checks.iter().find(|c| c.id == id).unwrap().status;
    assert_eq!(status_of("config"), CheckStatus::Ok);
    assert_eq!(status_of("mole_located"), CheckStatus::Error);
    assert_eq!(crewdeck_core::doctor::exit_code(&report), 9);
    assert_eq!(pkg::installed_in(&env), Ok(None));
}

fn report(mode: Mode, items: &[(ItemStatus, Option<&str>)]) -> ActionReport {
    ActionReport::new(
        mode,
        items
            .iter()
            .map(|(status, detail)| ActionItem {
                id: "i".into(),
                label: "i".into(),
                bytes: None,
                count: None,
                needs_privileges: detail.is_some(),
                status: *status,
                detail: detail.map(String::from),
            })
            .collect(),
        None,
    )
}

#[test]
fn report_needs_privileges_is_derived_from_items() {
    let blocked = (ItemStatus::Skipped, Some("needs_privileges"));
    let done = (ItemStatus::Done, None);
    assert!(report(Mode::Applied, &[done, blocked]).needs_privileges());
    assert!(!report(Mode::Applied, &[done]).needs_privileges());
    assert!(!report(Mode::Preview, &[]).needs_privileges());

    let item = |needs_privileges| SoftwareItem {
        id: "app:x".into(),
        name: "x".into(),
        source: "apt".into(),
        size_bytes: None,
        last_used: None,
        needs_privileges,
        status: ItemStatus::Pending,
        detail: None,
    };
    let sw = |items| SoftwareReport::new(Mode::Preview, items, None).needs_privileges();
    assert!(sw(vec![item(None), item(Some(true))]));
    assert!(!sw(vec![item(None), item(Some(false))]));
    assert!(!sw(vec![]));
}

#[test]
fn deserializing_a_report_with_incoherent_needs_privileges_fails() {
    let blocked = (ItemStatus::Skipped, Some("needs_privileges"));
    let r = report(Mode::Applied, &[blocked]);
    let json = serde_json::to_value(&r).unwrap();
    assert_eq!(
        serde_json::from_value::<ActionReport>(json.clone()).unwrap(),
        r
    );
    let mut bad = json;
    bad["needs_privileges"] = false.into();
    let e = serde_json::from_value::<ActionReport>(bad).unwrap_err();
    assert!(e.to_string().contains("needs_privileges"), "{e}");

    let sw = SoftwareReport::new(Mode::Preview, vec![], None);
    let mut bad = serde_json::to_value(&sw).unwrap();
    bad["needs_privileges"] = true.into();
    assert!(serde_json::from_value::<SoftwareReport>(bad).is_err());
}

#[test]
fn exit_3_only_when_nothing_could_be_done_for_privileges() {
    let blocked = (ItemStatus::Skipped, Some("needs_privileges"));
    let done = (ItemStatus::Done, None);
    assert_eq!(report(Mode::Applied, &[blocked, blocked]).exit_code(), 3);
    assert_eq!(report(Mode::Applied, &[blocked, done]).exit_code(), 0);
    assert_eq!(report(Mode::Applied, &[]).exit_code(), 0);
    assert_eq!(report(Mode::Preview, &[blocked]).exit_code(), 0);
}

#[test]
fn default_config() {
    let cfg = Config::load(Some(std::path::Path::new("/nonexistent/crewdeck.toml"))).unwrap();
    assert_eq!(
        cfg,
        Config {
            profile: Profile::Cli,
            core_source: None,
            mole_path: None,
            mcp: Default::default()
        }
    );
}

#[test]
fn config_reads_optional_fields() {
    let cfg = Config::parse(
        "profile = \"both\"\ncore_source = \"github:u/crewdeck\"\nmole_path = \"/opt/mole/mo\"\n",
    )
    .unwrap();
    assert_eq!(cfg.profile, Profile::Both);
    assert_eq!(cfg.core_source.as_deref(), Some("github:u/crewdeck"));
    assert_eq!(cfg.mole_path, Some("/opt/mole/mo".into()));
}

#[test]
fn invalid_profile_is_a_usage_error() {
    assert!(Config::parse("profile = \"nope\"").is_err());
    let dir = std::env::temp_dir().join(format!("crewdeck-core-test-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join("config.toml");
    std::fs::write(&file, "profile = \"nope\"").unwrap();
    let e = Config::load(Some(&file)).unwrap_err();
    assert_eq!((e.kind(), e.exit_code()), ("usage", 2));
}
