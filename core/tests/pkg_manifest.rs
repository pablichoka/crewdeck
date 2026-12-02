//! `manifest.json` (12.3): validación, compatibilidad y orden de versiones (12.4).

#[path = "fixtures/pkg/support.rs"]
mod support;

use crewdeck_core::contract::Platform;
use crewdeck_core::error::Error;
use crewdeck_core::pkg::manifest::{Index, Manifest, VersionKey};
use support::*;

fn parse(v: &serde_json::Value) -> Result<Manifest, Error> {
    Manifest::parse(&serde_json::to_vec(v).unwrap())
}

fn good() -> serde_json::Value {
    let t = tmp("manifest");
    write_package(&t.path().join("o"), &Spec::new("0.8.0-cd1"))
}

fn plat() -> Platform {
    Platform::current()
}

#[test]
fn a_good_manifest_parses_and_ignores_unknown_fields() {
    let m = parse(&good()).unwrap();
    assert_eq!(
        (m.version.as_str(), m.mole.version.as_str()),
        ("0.8.0-cd1", "0.8.0")
    );
    assert_eq!(m.mole.git_ref, "V0.8.0-linux");
    assert!(m.files.iter().any(|f| f.path == "mo" && f.mode == "755"));
}

#[test]
fn format_other_than_1_is_incompatible_everything_else_is_integrity() {
    let mut v = good();
    v["format"] = 2.into();
    assert!(matches!(parse(&v), Err(Error::CoreIncompatible(m)) if m.contains("format")));
    v["format"] = serde_json::Value::Null;
    assert!(matches!(parse(&v), Err(Error::CoreIncompatible(_))));

    for (field, value) in [
        ("version", serde_json::json!("../x")),
        ("root", serde_json::json!("a/b")),
        ("name", serde_json::json!("otro")),
        ("entrypoint", serde_json::json!("../mo")),
    ] {
        let mut v = good();
        v[field] = value;
        assert!(
            matches!(parse(&v), Err(Error::CoreIntegrityFailed(_))),
            "{field}"
        );
    }
    // `files`: ruta con `..`, modo raro, hash que no es SHA256, duplicado y sin entrypoint.
    for patch in [
        |v: &mut serde_json::Value| v["files"][0]["path"] = "../x".into(),
        |v: &mut serde_json::Value| v["files"][0]["mode"] = "4755".into(),
        |v: &mut serde_json::Value| v["files"][0]["sha256"] = "abc".into(),
        |v: &mut serde_json::Value| {
            let first = v["files"][0].clone();
            v["files"].as_array_mut().unwrap().push(first);
        },
        |v: &mut serde_json::Value| {
            v["files"]
                .as_array_mut()
                .unwrap()
                .retain(|f| f["path"] != "mo")
        },
    ] {
        let mut v = good();
        patch(&mut v);
        assert!(
            matches!(parse(&v), Err(Error::CoreIntegrityFailed(_))),
            "{v}"
        );
    }
}

#[test]
fn compatibility_covers_platform_schema_and_min_crewdeck() {
    let m = parse(&good()).unwrap();
    assert!(m.check_compat(&plat(), 1, "0.1.0").is_ok());
    assert!(m.check_compat(&plat(), 7, "9.0.0").is_ok());

    let other = Platform {
        os: "linux".into(),
        arch: "riscv64".into(),
    };
    assert!(matches!(
        m.check_compat(&other, 1, "0.1.0"),
        Err(Error::CoreIncompatible(_))
    ));

    let mut v = good();
    v["schema_compat"]["min"] = 2.into();
    let m = parse(&v).unwrap();
    let e = m.check_compat(&plat(), 1, "0.1.0").unwrap_err();
    assert!(
        matches!(&e, Error::CoreIncompatible(t) if t.contains("actualiza crewdeck con install.sh")),
        "{e}"
    );

    let mut v = good();
    v["schema_compat"]["max"] = 1.into();
    let m = parse(&v).unwrap();
    assert!(m.check_compat(&plat(), 1, "0.1.0").is_ok());
    assert!(matches!(
        m.check_compat(&plat(), 2, "0.1.0"),
        Err(Error::CoreIncompatible(_))
    ));

    let mut v = good();
    v["min_crewdeck"] = "0.10.0".into();
    let m = parse(&v).unwrap();
    assert!(m.check_compat(&plat(), 1, "0.9.9").is_err());
    assert!(m.check_compat(&plat(), 1, "0.10.0").is_ok());
}

#[test]
fn required_patches_depend_on_the_os() {
    let mut v = good();
    v["patches"] = serde_json::json!([]);
    let m = parse(&v).unwrap();
    assert!(
        matches!(m.check_patches(), Err(Error::CoreIntegrityFailed(t)) if t.contains("0001-no-"))
    );
    assert!(parse(&good()).unwrap().check_patches().is_ok());
    let mut mac = parse(&good()).unwrap();
    mac.os = "macos".into();
    assert_eq!(mac.required_patches(), ["0001-no-self-update.patch"]);
}

#[test]
fn version_order_puts_untagged_after_tagged_then_build_rev() {
    let k = VersionKey::from_version;
    assert!(k("0.8.0-cd1") < k("0.8.0-g5727040-cd1"));
    assert!(k("0.8.0-g5727040-cd1") < k("0.8.1-cd1"));
    assert!(k("0.8.0-cd1") < k("0.8.0-cd2"));
    assert!(k("0.9.0-cd1") < k("0.10.0-cd1"));
    assert!(k("0.8.0-cd1") == k("0.8.0-cd1"));

    let (a, b) = (parse(&good()).unwrap(), {
        let mut v = good();
        v["built_at"] = "2026-12-03T00:00:00Z".into();
        parse(&v).unwrap()
    });
    assert!(a.key() < b.key());
}

#[test]
fn index_picks_the_manifest_of_this_machine() {
    let p = plat();
    let text = serde_json::json!({"format": 1, "os": p.os, "version": "0.8.0-cd1",
        "packages": [{"arch": "otra", "manifest": "m1.json"}, {"arch": p.arch, "manifest": "m2.json"}]});
    let i = Index::parse(&serde_json::to_vec(&text).unwrap()).unwrap();
    assert_eq!(i.manifest_for(&p).unwrap(), "m2.json");
    let none = Platform {
        os: p.os.clone(),
        arch: "x".into(),
    };
    assert!(matches!(
        i.manifest_for(&none),
        Err(Error::CorePackageNotFound(_))
    ));
    let wrong_os = Platform {
        os: "freebsd".into(),
        arch: p.arch.clone(),
    };
    assert!(matches!(
        i.manifest_for(&wrong_os),
        Err(Error::CorePackageNotFound(_))
    ));

    let mut bad = text.clone();
    bad["format"] = 2.into();
    assert!(matches!(
        Index::parse(&serde_json::to_vec(&bad).unwrap()),
        Err(Error::CoreIncompatible(_))
    ));
    let mut bad = text;
    bad["packages"][0]["manifest"] = "../m.json".into();
    assert!(Index::parse(&serde_json::to_vec(&bad).unwrap()).is_err());
}
