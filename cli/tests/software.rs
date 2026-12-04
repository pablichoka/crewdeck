//! `crewdeck software leftovers|uninstall` contra el binario real, con `HOME` de prueba, una
//! Papelera falsa (`CREWDECK_TRASH_DIR`, solo existe en compilaciones de depuración) y carpetas de
//! apps falsas. No toca la Papelera ni las apps del sistema.

use serde_json::Value;
use std::fs;
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};

struct Env {
    root: PathBuf,
}

impl Env {
    fn new(tag: &str) -> Env {
        let root =
            std::env::temp_dir().join(format!("crewdeck-clisw-{}-{tag}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        for d in [
            "home/Library/Caches",
            "home/Library/Preferences",
            "Applications",
            "data",
        ] {
            fs::create_dir_all(root.join(d)).unwrap();
        }
        Env { root }
    }

    fn app(&self, stem: &str, id: &str) -> PathBuf {
        let app = self.root.join(format!("Applications/{stem}.app"));
        fs::create_dir_all(app.join("Contents/MacOS")).unwrap();
        fs::write(
            app.join("Contents/Info.plist"),
            format!(
                "<plist><dict><key>CFBundleIdentifier</key><string>{id}</string></dict></plist>"
            ),
        )
        .unwrap();
        fs::write(app.join("Contents/MacOS/bin"), vec![0u8; 100]).unwrap();
        app
    }

    fn file(&self, rel: &str, len: usize) -> PathBuf {
        let p = self.root.join("home/Library").join(rel);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(&p, vec![1u8; len]).unwrap();
        p
    }

    fn run(&self, args: &[&str]) -> Output {
        Command::new(env!("CARGO_BIN_EXE_crewdeck"))
            .args(["--config", "/nonexistent/crewdeck.toml"])
            .args(args)
            .arg("--json")
            .env("HOME", self.root.join("home"))
            .env("XDG_DATA_HOME", self.root.join("data"))
            .env("CREWDECK_TEST_APP_ROOTS", self.root.join("Applications"))
            .env("CREWDECK_TEST_CASKROOMS", self.root.join("none"))
            .env("CREWDECK_TEST_RECEIPTS", self.root.join("none"))
            .env("CREWDECK_TRASH_DIR", self.root.join("trash"))
            .output()
            .unwrap()
    }

    fn trash(&self) -> PathBuf {
        self.root.join("trash")
    }
}

impl Drop for Env {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

fn json(o: &Output) -> Value {
    serde_json::from_slice(&o.stdout).unwrap_or_else(|e| {
        panic!("{e}: {}", String::from_utf8_lossy(&o.stdout));
    })
}

fn code(o: &Output) -> i32 {
    o.status.code().unwrap()
}

#[test]
fn leftovers_by_bundle_id_and_by_path_are_read_only() {
    let e = Env::new("left");
    let app = e.app("Foo", "com.acme.foo");
    let cache = e.file("Caches/com.acme.foo/x", 7);
    e.file("Preferences/com.acme.foo.plist", 3);
    for arg in ["com.acme.foo", app.to_str().unwrap()] {
        let o = e.run(&["software", "leftovers", arg]);
        assert_eq!(code(&o), 0, "{}", String::from_utf8_lossy(&o.stdout));
        let v = json(&o);
        assert_eq!(v["schema_version"], 1);
        assert_eq!(v["kind"], "software_leftovers");
        assert_eq!(v["data"]["app"]["bundle_id"], "com.acme.foo");
        assert_eq!(v["data"]["app"]["running"], false);
        let l = v["data"]["leftovers"].as_array().unwrap();
        assert_eq!(l.len(), 2);
        assert!(l
            .iter()
            .all(|x| x["confidence"] == "exacta" && x["preselected"] == true));
        assert_eq!(v["data"]["preselected_bytes"], 10);
    }
    assert!(app.exists() && cache.exists() && !e.trash().exists());
}

#[test]
fn uninstall_preview_then_apply_moves_to_trash_and_audits_counts_only() {
    let e = Env::new("apply");
    let app = e.app("Foo", "com.acme.foo");
    let cache = e.file("Caches/com.acme.foo/x", 7);
    let keep = e.file("Preferences/com.acme.foo.plist", 3);
    let args = ["software", "uninstall", "com.acme.foo", "--items"];
    let cache_s = cache.parent().unwrap().to_str().unwrap();

    let o = e.run(&[args[0], args[1], args[2], args[3], cache_s]);
    assert_eq!(code(&o), 0);
    let v = json(&o);
    assert_eq!(v["kind"], "software_uninstall");
    assert_eq!(v["data"]["mode"], "preview");
    assert!(app.exists());

    // Sin confirmación: uso (2), nada se mueve.
    let o = e.run(&[args[0], args[1], args[2], args[3], cache_s, "--apply"]);
    assert_eq!(code(&o), 2);
    assert_eq!(json(&o)["error"]["kind"], "usage");
    assert!(app.exists());

    let o = e.run(&[
        args[0],
        args[1],
        args[2],
        args[3],
        cache_s,
        "--apply",
        "--confirm",
        "DESINSTALAR",
    ]);
    assert_eq!(code(&o), 0, "{}", String::from_utf8_lossy(&o.stdout));
    let v = json(&o);
    assert_eq!(v["data"]["mode"], "applied");
    let plist = 100
        + 7
        + fs::metadata(e.root.join("trash/Foo.app/Contents/Info.plist"))
            .unwrap()
            .len();
    assert_eq!(v["data"]["freed_bytes"], plist);
    for i in v["data"]["items"].as_array().unwrap() {
        assert_eq!(i["status"], "done");
        assert!(Path::new(i["trash_path"].as_str().unwrap()).starts_with(e.trash()));
    }
    assert!(!app.exists() && !cache.exists() && keep.exists());

    // Registro de auditoría: eventos y recuentos, sin rutas.
    let log = fs::read_to_string(e.root.join("data/crewdeck/mcp-audit.log")).unwrap();
    let events: Vec<Value> = log
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    // Cada intento se audita: el rechazado por falta de confirmación y el que sí se aplicó.
    let names: Vec<&str> = events
        .iter()
        .map(|v| v["event"].as_str().unwrap())
        .collect();
    assert_eq!(names, ["started", "failed", "started", "finished"]);
    assert_eq!(events[1]["detail"]["error"], "usage");
    assert_eq!(events[3]["tool"], "software_uninstall");
    assert_eq!(events[3]["detail"]["done"], 2);
    assert!(!log.contains("com.acme"), "{log}");

    // Repetirlo es inofensivo: la app ya no está.
    let o = e.run(&[
        args[0],
        args[1],
        args[2],
        args[3],
        cache_s,
        "--apply",
        "--confirm",
        "DESINSTALAR",
    ]);
    assert_eq!(code(&o), 10);
    assert_eq!(json(&o)["error"]["kind"], "app_not_found");
}

#[test]
fn protected_running_and_unlisted_are_refused_with_contract_errors() {
    let e = Env::new("refuse");
    let apple = e.app("Safari", "com.apple.Safari");
    let o = e.run(&["software", "leftovers", apple.to_str().unwrap()]);
    assert_eq!(code(&o), 10);
    assert_eq!(json(&o)["error"]["kind"], "app_protected");

    let app = e.app("Foo", "com.acme.foo");
    let victim = e.root.join("home/Documents/precious.txt");
    fs::create_dir_all(victim.parent().unwrap()).unwrap();
    fs::write(&victim, "x").unwrap();
    let o = e.run(&[
        "software",
        "uninstall",
        "com.acme.foo",
        "--items",
        victim.to_str().unwrap(),
        "--apply",
        "--confirm",
        "DESINSTALAR",
    ]);
    assert_eq!(code(&o), 2);
    assert!(victim.exists() && app.exists());

    let script = app.join("Contents/MacOS/run");
    fs::write(&script, "sleep 30\n").unwrap();
    let mut child = Command::new("sh").arg(&script).spawn().unwrap();
    std::thread::sleep(std::time::Duration::from_millis(300));
    let o = e.run(&[
        "software",
        "uninstall",
        "com.acme.foo",
        "--apply",
        "--confirm",
        "DESINSTALAR",
    ]);
    let _ = child.kill();
    let _ = child.wait();
    assert_eq!(code(&o), 10);
    assert_eq!(json(&o)["error"]["kind"], "app_running");
    assert!(app.exists());
}

#[test]
fn only_one_destructive_operation_at_a_time() {
    let e = Env::new("lock");
    let app = e.app("Foo", "com.acme.foo");
    // Quien tenga el candado de apply (clean/optimize por MCP, otro uninstall) lo bloquea.
    let path = e.root.join("data/crewdeck/mcp-apply.lock");
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    let held = fs::File::create(&path).unwrap();
    // SAFETY: flock sobre un descriptor abierto.
    assert_eq!(unsafe { libc::flock(held.as_raw_fd(), libc::LOCK_EX) }, 0);
    let o = e.run(&[
        "software",
        "uninstall",
        "com.acme.foo",
        "--apply",
        "--confirm",
        "DESINSTALAR",
    ]);
    assert_eq!(code(&o), 1, "{}", String::from_utf8_lossy(&o.stdout));
    assert_eq!(json(&o)["error"]["kind"], "backend_failed");
    assert!(app.exists());
    drop(held);
    let o = e.run(&[
        "software",
        "uninstall",
        "com.acme.foo",
        "--apply",
        "--confirm",
        "DESINSTALAR",
    ]);
    assert_eq!(code(&o), 0);
}
