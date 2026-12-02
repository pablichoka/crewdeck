//! Verificación de paquetes (12.6): `SHA256SUMS`, firma minisign y SHA256 de cada fichero del
//! árbol. Claves de prueba de `core/tests/fixtures/pkg/`.

#[path = "fixtures/pkg/support.rs"]
mod support;

use crewdeck_core::error::Error;
use crewdeck_core::pkg::manifest::Manifest;
use crewdeck_core::pkg::util::sha256_hex;
use crewdeck_core::pkg::verify::{verify_signature, verify_tree, Signature, Sums};
use support::*;

fn integrity(e: Error) -> String {
    match e {
        Error::CoreIntegrityFailed(m) => m,
        other => panic!("se esperaba core_integrity_failed y fue {other:?}"),
    }
}

#[test]
fn sums_parse_both_separators_and_reject_junk() {
    let h = sha256_hex(b"x");
    let ok = format!("{h}  a.tar.gz\n{h} *b.json\n\n");
    let s = Sums::parse(ok.as_bytes()).unwrap();
    assert_eq!(s.get("a.tar.gz"), Some(h.as_str()));
    assert_eq!(s.get("b.json"), Some(h.as_str()));
    assert!(s.check_bytes("a.tar.gz", b"x").is_ok());
    assert!(integrity(s.check_bytes("a.tar.gz", b"y").unwrap_err()).contains("no coincide"));
    assert!(integrity(s.check_bytes("c", b"x").unwrap_err()).contains("no figura"));
    for bad in [
        String::new(),
        format!("{h}  ../x\n"),
        format!("{h}  a\n{h}  a\n"),
        "zz  a\n".to_string(),
        format!("{}  a\n", &h[1..]),
    ] {
        assert!(Sums::parse(bad.as_bytes()).is_err(), "{bad:?}");
    }
}

#[test]
fn signature_is_mandatory_only_with_an_embedded_key() {
    let (good, other) = (key("test"), key("other"));
    let sums = b"abc  x\n";
    let sig = good.sign(sums);

    // Sin clave embebida: se acepta sin firma, y una firma presente no se mira.
    assert_eq!(
        verify_signature(sums, None, None).unwrap(),
        Signature::Unsigned
    );
    assert_eq!(
        verify_signature(sums, Some(sig.as_bytes()), None).unwrap(),
        Signature::Unsigned
    );
    // Con clave: firma buena, ausente, ajena, de otro contenido y basura.
    let with = Some(good.line.as_str());
    assert_eq!(
        verify_signature(sums, Some(sig.as_bytes()), with).unwrap(),
        Signature::Verified
    );
    let msg = integrity(verify_signature(sums, None, with).unwrap_err());
    assert!(msg.contains("falta SHA256SUMS.minisig"), "{msg}");
    let foreign = other.sign(sums);
    assert!(verify_signature(sums, Some(foreign.as_bytes()), with).is_err());
    assert!(verify_signature(b"otro\n", Some(sig.as_bytes()), with).is_err());
    assert!(verify_signature(sums, Some(b"basura"), with).is_err());
    assert!(verify_signature(sums, Some(sig.as_bytes()), Some("no-es-una-clave")).is_err());
}

fn deployed() -> (TempDir, std::path::PathBuf, Manifest) {
    let t = tmp("verify");
    let spec = Spec::new("0.8.0-cd1");
    let m =
        Manifest::parse(&serde_json::to_vec(&write_package(&t.path().join("o"), &spec)).unwrap())
            .unwrap();
    let tree = t.path().join("tree");
    for (p, (c, mode)) in spec.tree() {
        let f = tree.join(&p);
        std::fs::create_dir_all(f.parent().unwrap()).unwrap();
        std::fs::write(&f, c).unwrap();
        std::fs::set_permissions(&f, std::os::unix::fs::PermissionsExt::from_mode(mode)).unwrap();
    }
    (t, tree, m)
}

use crewdeck_core::pkg::util::TempDir;

#[test]
fn tree_verification_catches_changes_extras_and_missing_files() {
    let (_t, tree, m) = deployed();
    assert_eq!(verify_tree(&tree, &m).unwrap(), m.files.len());

    // `.crewdeck-manifest.json` lo añade crewdeck y no cuenta.
    std::fs::write(tree.join(".crewdeck-manifest.json"), "{}").unwrap();
    assert!(verify_tree(&tree, &m).is_ok());

    std::fs::write(tree.join("LICENSE"), "cambiado\n").unwrap();
    assert!(integrity(verify_tree(&tree, &m).unwrap_err()).contains("LICENSE no coincide"));
    std::fs::write(tree.join("LICENSE"), "GPL-3.0 de prueba\n").unwrap();

    std::fs::write(tree.join("sobra"), "x").unwrap();
    assert!(integrity(verify_tree(&tree, &m).unwrap_err()).contains("sobran 1"));
    std::fs::remove_file(tree.join("sobra")).unwrap();

    std::fs::remove_file(tree.join("status.json")).unwrap();
    assert!(integrity(verify_tree(&tree, &m).unwrap_err()).contains("faltan 1"));
}

#[test]
fn tree_verification_checks_modes_and_refuses_links() {
    let (_t, tree, m) = deployed();
    let mo = tree.join("mo");
    std::fs::set_permissions(&mo, std::os::unix::fs::PermissionsExt::from_mode(0o644)).unwrap();
    assert!(integrity(verify_tree(&tree, &m).unwrap_err()).contains("permisos"));
    std::fs::set_permissions(&mo, std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
    assert!(verify_tree(&tree, &m).is_ok());

    std::os::unix::fs::symlink("/etc/passwd", tree.join("enlace")).unwrap();
    assert!(integrity(verify_tree(&tree, &m).unwrap_err())
        .contains("no es un fichero ni un directorio"));
}
