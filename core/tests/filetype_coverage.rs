//! `filetypes coverage`: recorrido real de una carpeta temporal.

use crewdeck_core::error::Error;
use crewdeck_core::filetype::{coverage, Catalog, CoverageOptions, ExcludeRule};
use std::fs;
use std::path::PathBuf;

fn fresh(name: &str) -> PathBuf {
    let dir = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join(name);
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    dir
}

#[test]
fn counts_bytes_by_classification() {
    let d = fresh("filetype_coverage");
    fs::write(d.join("a.jpg"), vec![0u8; 100]).unwrap();
    fs::write(d.join("b.zzz9"), vec![0u8; 40]).unwrap();
    fs::write(d.join("c.ZZZ9"), vec![0u8; 20]).unwrap();
    fs::write(d.join("noext"), vec![1u8; 7]).unwrap();
    fs::write(d.join("script"), b"#!/bin/sh\n").unwrap(); // firma: 10 bytes clasificados
    fs::create_dir_all(d.join("sub/Foo.app/Contents")).unwrap();
    fs::write(d.join("sub/Foo.app/Contents/weird.qqq1"), vec![0u8; 50]).unwrap();
    fs::write(d.join("sub/x.tar.gz"), vec![0u8; 5]).unwrap();
    #[cfg(unix)]
    std::os::unix::fs::symlink(d.join("a.jpg"), d.join("link.jpg")).unwrap();

    let c = coverage(&d).unwrap();
    assert_eq!(c.total_bytes, 100 + 40 + 20 + 7 + 10 + 50 + 5);
    assert_eq!(c.classified_bytes, 100 + 10 + 50 + 5);
    assert_eq!(
        c.unclassified,
        vec![("zzz9".to_string(), 60), ("(sin extensión)".to_string(), 7),]
    );
}

#[test]
fn single_file_and_missing_path() {
    let d = fresh("filetype_coverage_single");
    let f = d.join("only.png");
    fs::write(&f, vec![0u8; 9]).unwrap();
    let c = coverage(&f).unwrap();
    assert_eq!((c.total_bytes, c.classified_bytes), (9, 9));
    assert!(c.unclassified.is_empty());
    assert!(matches!(coverage(&d.join("nope")), Err(Error::Usage(_))));
}

fn write(root: &std::path::Path, rel: &str, len: usize) {
    let p = root.join(rel);
    fs::create_dir_all(p.parent().unwrap()).unwrap();
    fs::write(p, vec![0u8; len]).unwrap();
}

fn rule(pattern: &str, reason: &str) -> ExcludeRule {
    ExcludeRule {
        pattern: pattern.to_string(),
        reason: reason.to_string(),
    }
}

#[test]
fn path_rules_count_as_classified() {
    let d = fresh("filetype_coverage_paths");
    let home = d.join("home");
    write(&home, "Library/Caches/app/blob", 30);
    write(&home, "proj/postgres/data/base/1/2", 40);
    write(&home, "proj/data/blob", 5);
    let opts = CoverageOptions {
        home: Some(home.clone()),
        exclude: vec![],
    };
    let c = Catalog::builtin().coverage_with(&d, &opts).unwrap();
    assert_eq!((c.total_bytes, c.classified_bytes), (75, 70));
    assert_eq!(c.unclassified, vec![("(sin extensión)".to_string(), 5)]);
    assert!(c.excluded.is_empty());
}

#[test]
fn exclusions_are_subtracted_and_reported_with_their_reason() {
    let d = fresh("filetype_coverage_exclude");
    let home = d.join("home");
    write(&home, ".npm/_cacache/a", 30);
    write(&home, ".npm/_cacache/b", 10);
    write(&home, "docs/x.png", 7);
    write(&home, "docs/mystery", 3);
    write(&home, "skip/y.zzz9", 100);
    let skip = format!("{}/skip/**", home.display());
    let opts = CoverageOptions {
        home: Some(home.clone()),
        exclude: vec![
            rule("~/.npm/_cacache/**", "caché opaca"),
            rule(&skip, "indicado a mano"),
            rule("~/nada/**", "no casa con nada"),
        ],
    };
    let c = Catalog::builtin().coverage_with(&home, &opts).unwrap();
    assert_eq!((c.total_bytes, c.classified_bytes), (10, 7));
    assert_eq!(c.unclassified, vec![("(sin extensión)".to_string(), 3)]);
    // Solo las reglas que casaron, con bytes, ficheros y motivo; de mayor a menor.
    let got: Vec<_> = c
        .excluded
        .iter()
        .map(|e| (e.pattern.as_str(), e.reason.as_str(), e.bytes, e.files))
        .collect();
    assert_eq!(
        got,
        vec![
            (skip.as_str(), "indicado a mano", 100, 1),
            ("~/.npm/_cacache/**", "caché opaca", 40, 2),
        ]
    );
}

#[test]
fn coverage_without_options_excludes_nothing() {
    let d = fresh("filetype_coverage_noexclude");
    write(&d, ".npm/_cacache/a", 30);
    let c = coverage(&d).unwrap();
    assert_eq!(c.total_bytes, 30);
    assert!(c.excluded.is_empty());
}

#[test]
fn builtin_options_add_defaults_extras_and_validate() {
    let off = CoverageOptions::builtin(false, &[]).unwrap();
    assert!(off.exclude.is_empty());
    let on = CoverageOptions::builtin(true, &["/x/**".to_string()]).unwrap();
    assert!(on.exclude.len() > 1);
    assert!(on.exclude.iter().all(|r| !r.reason.is_empty()));
    assert!(on.exclude.iter().any(|r| r.pattern == "/x/**"));
    assert!(CoverageOptions::builtin(true, &["relativo".to_string()]).is_err());
}
