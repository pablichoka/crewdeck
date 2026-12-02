//! 1b.2 y 1b.3: resolución del clasificador (nombre, compuesta, extensión, firma, overrides).

use crewdeck_core::filetype::{classify, Catalog};
use std::fs;
use std::path::PathBuf;

fn cat(name: &str) -> String {
    classify(name, false, None).category
}

#[test]
fn jpg_upper_is_image() {
    let k = classify("A.JPG", false, None);
    assert_eq!(k.category, "image");
    assert_eq!(k.label.as_deref(), Some("IMAGEN"));
    assert_eq!(k.extension.as_deref(), Some("jpg"));
}

#[test]
fn compound_beats_simple() {
    let k = classify("x.tar.gz", false, None);
    assert_eq!(k.extension.as_deref(), Some("tar.gz"));
    assert_eq!(k.category, "archive");
    assert_eq!(
        classify("backup.2024.TAR.XZ", false, None)
            .extension
            .as_deref(),
        Some("tar.xz")
    );
}

#[test]
fn simple_extension_when_compound_unknown() {
    let k = classify("x.old.zip", false, None);
    assert_eq!(
        (k.category.as_str(), k.extension.as_deref()),
        ("archive", Some("zip"))
    );
}

#[test]
fn unknown_has_no_label() {
    let k = classify("x.zzz9", false, None);
    assert_eq!((k.category.as_str(), k.label), ("other", None));
}

#[test]
fn exact_name_beats_extension() {
    assert_eq!(cat("Dockerfile"), "code");
    assert_eq!(cat(".DS_Store"), "system");
    assert_eq!(cat(".gitignore"), "config");
    assert_eq!(cat("Makefile"), "code");
}

#[test]
fn leading_dot_is_not_an_extension() {
    let k = classify(".zzzunknown", false, None);
    assert_eq!((k.category.as_str(), k.extension), ("other", None));
    assert_eq!(classify("noext", false, None).extension, None);
    assert_eq!(classify("trailing.", false, None).extension, None);
}

#[test]
fn plan_ambiguities() {
    for (name, want) in [
        ("a.ts", "code"),
        ("a.json", "data"),
        ("a.sql", "code"),
        ("a.svg", "image"),
        ("a.plist", "config"),
        ("a.md", "document"),
        ("a.txt", "document"),
        ("a.html", "code"),
        ("a.css", "code"),
        ("a.sh", "code"),
        ("a.dmg", "disk_image"),
        ("a.pkg", "installer"),
        ("a.mp4", "video"),
    ] {
        assert_eq!(cat(name), want, "{name}");
    }
}

#[test]
fn ts_with_mpeg_ts_signature_is_video() {
    let mut head = vec![0u8; 512];
    for i in [0, 188, 376] {
        head[i] = 0x47;
    }
    assert_eq!(classify("clip.ts", false, Some(&head)).category, "video");
    assert_eq!(
        classify("main.ts", false, Some(b"import x from 'y';")).category,
        "code"
    );
}

#[test]
fn directories_have_no_label_except_app() {
    let k = classify("Safari.app", true, None);
    assert_eq!(
        (k.category.as_str(), k.label.as_deref()),
        ("app", Some("APP"))
    );
    let k = classify("Documents", true, None);
    assert_eq!(
        (k.category.as_str(), k.label, k.extension),
        ("other", None, None)
    );
    assert_eq!(classify("photos.jpg", true, None).category, "other");
}

#[test]
fn signatures_without_extension() {
    let cases: [(&[u8], &str); 8] = [
        (&[0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1], "executable"),
        (&[0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 2], "executable"),
        (&[0x7f, b'E', b'L', b'F', 2, 1, 1, 0], "executable"),
        (b"%PDF-1.7\n", "document"),
        (b"SQLite format 3\0\x10\0", "database"),
        (b"#!/bin/sh\necho\n", "code"),
        (&[0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 0x34], "other"), // clase de Java
        (b"plain bytes", "other"),
    ];
    for (head, want) in cases {
        assert_eq!(
            classify("blob", false, Some(head)).category,
            want,
            "{head:?}"
        );
    }
    // Sin `head` no hay firma.
    assert_eq!(classify("blob", false, None).category, "other");
}

#[test]
fn signature_also_applies_to_unknown_extension_but_not_to_known_ones() {
    let elf = [0x7f, b'E', b'L', b'F', 2, 1, 1, 0];
    let k = classify("libfoo.zzz1", false, Some(&elf));
    assert_eq!(
        (k.category.as_str(), k.extension.as_deref()),
        ("executable", Some("zzz1"))
    );
    assert_eq!(
        classify("notes.txt", false, Some(&elf)).category,
        "document"
    );
}

#[test]
fn signatures_from_real_files() {
    let dir = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join("filetype_classify");
    fs::create_dir_all(&dir).unwrap();
    for (file, bytes, want) in [
        (
            "sig_elf",
            &[0x7f, b'E', b'L', b'F', 2, 1, 1, 0][..],
            "executable",
        ),
        ("sig_pdf", b"%PDF-1.4\n%\xe2\xe3", "document"),
        ("sig_sh", b"#!/usr/bin/env bash\n", "code"),
    ] {
        let p = dir.join(file);
        fs::write(&p, bytes).unwrap();
        let mut head = vec![0u8; 512];
        let n = std::io::Read::read(&mut fs::File::open(&p).unwrap(), &mut head).unwrap();
        head.truncate(n);
        assert_eq!(classify(file, false, Some(&head)).category, want, "{file}");
    }
}

const BASE: &str = r#"
schema_version = 1
[categories.image]
label = "IMAGEN"
[categories.code]
label = "CÓDIGO"
[extensions]
jpg = "image"
zzz = "code"
[names]
"Special" = "code"
"#;

#[test]
fn override_wins() {
    let over = r#"
schema_version = 1
[categories.vm]
label = "VM"
[extensions]
jpg = "code"
zzz9 = "vm"
[names]
"Special" = "vm"
"#;
    let c = Catalog::from_toml(BASE, over).unwrap();
    assert_eq!(c.classify("a.jpg", false, None).category, "code");
    assert_eq!(
        c.classify("a.jpg", false, None).label.as_deref(),
        Some("CÓDIGO")
    );
    assert_eq!(
        c.classify("a.zzz9", false, None).label.as_deref(),
        Some("VM")
    );
    assert_eq!(c.classify("Special", false, None).category, "vm");
    // Lo que las overrides no tocan sigue como estaba.
    assert_eq!(c.classify("a.zzz", false, None).category, "code");
    // Sin overrides, lo generado manda.
    let plain = Catalog::from_toml(BASE, "schema_version = 1\n").unwrap();
    assert_eq!(plain.classify("a.jpg", false, None).category, "image");
}

#[test]
fn category_without_label_entry_has_no_label() {
    let c = Catalog::from_toml(
        BASE,
        "schema_version = 1\n[extensions]\nqqq = \"nolabel\"\n",
    )
    .unwrap();
    let k = c.classify("a.qqq", false, None);
    assert_eq!((k.category.as_str(), k.label), ("nolabel", None));
}

#[test]
fn bad_data_is_rejected() {
    assert!(Catalog::from_toml("schema_version = 2\n", "schema_version = 1\n").is_err());
    assert!(Catalog::from_toml(BASE, "schema_version = 1\nbogus = 1\n").is_err());
    assert!(Catalog::from_toml(BASE, "not toml [").is_err());
}
