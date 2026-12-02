//! `filetypes coverage`: recorrido real de una carpeta temporal.

use crewdeck_core::error::Error;
use crewdeck_core::filetype::coverage;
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
