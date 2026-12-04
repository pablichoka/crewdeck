//! Soporte de las pruebas de `pkg` y `doctor`: construye paquetes de Mole falsos pero válidos
//! (`mo` es un script `sh`), los firma con la clave de prueba y sirve orígenes HTTP locales.
//! Se incluye con `#[path]` desde cada `core/tests/pkg_*.rs` y `doctor_*.rs`.
//!
//! LAS CLAVES DE `core/tests/fixtures/pkg/` SON DE PRUEBA, SIN CONTRASEÑA. No firman nada real.
#![allow(dead_code)]

use crewdeck_core::config::Config;
use crewdeck_core::contract::Platform;
use crewdeck_core::error::current_euid;
use crewdeck_core::pkg::util::{sha256_hex, TempDir};
use crewdeck_core::pkg::Env;
use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

pub const FIXTURES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures");

/// Todos los tests que crean directorios se ejecutan de uno en uno: `Command::spawn` hace
/// `fork` y, hasta el `exec`, el hijo tiene copia de los descriptores de otros hilos, así que
/// el `flock` de un test sigue tomado un instante después de soltarlo. El CLI real es de un
/// solo hilo y no lo sufre. El guarda se suelta al terminar el hilo del test.
fn serialize_test() {
    use std::cell::RefCell;
    use std::sync::{Mutex, MutexGuard};
    static LOCK: Mutex<()> = Mutex::new(());
    thread_local! {
        static HELD: RefCell<Option<MutexGuard<'static, ()>>> = const { RefCell::new(None) };
    }
    HELD.with(|h| {
        if h.borrow().is_none() {
            *h.borrow_mut() = Some(LOCK.lock().unwrap_or_else(|e| e.into_inner()));
        }
    });
}

pub fn tmp(tag: &str) -> TempDir {
    serialize_test();
    TempDir::new_in(&std::env::temp_dir(), &format!("crewdeck-r21-{tag}-")).unwrap()
}

pub fn env_in(root: &Path) -> Env {
    let home = root.join("home");
    std::fs::create_dir_all(&home).unwrap();
    Env {
        datos: root.join("datos"),
        home: Some(home),
        platform: Platform::current(),
        euid: current_euid(),
        github_api: None,
        token_env: None,
        mole_env: None,
        pubkey: None,
        default_source: None,
    }
}

pub fn cfg() -> Config {
    Config::default()
}

// ---------------------------------------------------------------------------------------------
// Claves de prueba

pub struct Key {
    sk: minisign::SecretKey,
    pk: minisign::PublicKey,
    /// La línea `RW…` que se embebe con `CREWDECK_CORE_PUBKEY`.
    pub line: String,
}

pub fn key(name: &str) -> Key {
    let read = |ext: &str| std::fs::read_to_string(format!("{FIXTURES}/pkg/{name}.{ext}")).unwrap();
    let pk_text = read("pub");
    Key {
        sk: minisign::SecretKeyBox::from_string(&read("key"))
            .unwrap()
            .into_unencrypted_secret_key()
            .unwrap(),
        pk: minisign::PublicKeyBox::from_string(&pk_text)
            .unwrap()
            .into_public_key()
            .unwrap(),
        line: pk_text.lines().nth(1).unwrap().to_string(),
    }
}

impl Key {
    pub fn sign(&self, data: &[u8]) -> String {
        minisign::sign(
            Some(&self.pk),
            &self.sk,
            std::io::Cursor::new(data),
            Some("prueba"),
            Some("firma de prueba de crewdeck"),
        )
        .unwrap()
        .to_string()
    }
}

// ---------------------------------------------------------------------------------------------
// Paquetes

pub const STATUS: &str = include_str!("status.raw.json");

/// `mo` falso: `--version`, `status --json` y `analyze --json <carpeta>`.
fn mo_script(mole_version: &str, extra: &str) -> String {
    format!(
        r#"#!/bin/sh
d=$(dirname "$0")
{extra}
case "$1 $2" in
  "--version "*|"-V "*) printf 'Mole version {mole_version}\n' ;;
  "status --json") cat "$d/status.json" ;;
  "analyze --json")
    dir="$3"; sep=""; total=0
    printf '{{"scan_status":"complete","path":"%s","overview":false,"total_size":6144,"total_files":3,"entries":[' "$dir"
    for f in "$dir"/*; do
      printf '%s{{"scan_status":"complete","name":"%s","path":"%s","size":1024,"is_dir":false}}' "$sep" "$(basename "$f")" "$f"
      sep=","
    done
    printf '],"large_files":[]}}\n' ;;
  *) echo "uso: mo ..." >&2; exit 2 ;;
esac
"#
    )
}

#[derive(Clone)]
pub struct Spec {
    pub version: String,
    pub mole_version: String,
    pub tagged: bool,
    pub build_rev: u64,
    pub built_at: String,
    pub os: String,
    pub arch: String,
    pub schema_min: u32,
    pub schema_max: Option<u32>,
    pub min_crewdeck: String,
    pub patches: Vec<String>,
    /// Líneas de `sh` que van al principio de `mo` (para provocar fallos).
    pub mo_extra: String,
    /// Ficheros extra o sustituidos: ruta → (contenido, modo).
    pub files: BTreeMap<String, (Vec<u8>, u32)>,
    /// Ficheros que se quitan del árbol.
    pub drop: Vec<String>,
}

impl Spec {
    pub fn new(version: &str) -> Spec {
        let p = Platform::current();
        Spec {
            version: version.to_string(),
            mole_version: version.split('-').next().unwrap().to_string(),
            tagged: !version.contains("-g"),
            build_rev: 1,
            built_at: "2026-12-02T10:00:00Z".to_string(),
            patches: if p.os == "macos" {
                vec!["0001-no-self-update.patch".to_string()]
            } else {
                vec!["0001-no-sudo.patch".to_string()]
            },
            os: p.os,
            arch: p.arch,
            schema_min: 1,
            schema_max: None,
            min_crewdeck: "0.1.0".to_string(),
            mo_extra: String::new(),
            files: BTreeMap::new(),
            drop: Vec::new(),
        }
    }

    pub fn root(&self) -> String {
        format!("mole-{}-{}-{}", self.version, self.os, self.arch)
    }

    pub fn archive_name(&self) -> String {
        format!("{}.tar.gz", self.root())
    }

    pub fn manifest_name(&self) -> String {
        format!(
            "mole-{}-{}-{}.manifest.json",
            self.version, self.os, self.arch
        )
    }

    pub fn tree(&self) -> BTreeMap<String, (Vec<u8>, u32)> {
        let mut t: BTreeMap<String, (Vec<u8>, u32)> = BTreeMap::new();
        let mut put = |p: &str, c: &str, m: u32| {
            t.insert(p.to_string(), (c.as_bytes().to_vec(), m));
        };
        put("mo", &mo_script(&self.mole_version, &self.mo_extra), 0o755);
        put("status.json", STATUS, 0o644);
        put("LICENSE", "GPL-3.0 de prueba\n", 0o644);
        put("CREWDECK-NOTICE.md", "aviso de prueba\n", 0o644);
        if self.os == "macos" {
            put(
                "lib/manage/update.sh",
                "# Managed by Crewdeck: use crewdeck core update\n",
                0o755,
            );
        } else {
            put(
                "bin/update.sh",
                "if ! mole_runs_installed_tree; then exit 1; fi\n",
                0o755,
            );
            put(
                "lib/core/base.sh",
                "mole_runs_installed_tree() { return 1; }\n",
                0o644,
            );
            put(
                "lib/core/common.sh",
                "mole_sudo_ready() {\n    [[ \"${MOLE_NO_SUDO:-}\" == 1 ]] && return 1\n    sudo -n true\n}\n",
                0o644,
            );
        }
        for (p, v) in &self.files {
            t.insert(p.clone(), v.clone());
        }
        for p in &self.drop {
            t.remove(p);
        }
        t
    }
}

/// `.tar.gz` con una raíz y sus ficheros (dueño 0:0, fechas a 0).
pub fn targz(root: &str, files: &BTreeMap<String, (Vec<u8>, u32)>) -> Vec<u8> {
    let mut b = tar::Builder::new(Vec::new());
    let mut dir = tar::Header::new_gnu();
    dir.set_entry_type(tar::EntryType::Directory);
    dir.set_mode(0o755);
    dir.set_size(0);
    dir.set_cksum();
    b.append_data(&mut dir, format!("{root}/"), std::io::empty())
        .unwrap();
    for (path, (data, mode)) in files {
        let mut h = tar::Header::new_gnu();
        h.set_size(data.len() as u64);
        h.set_mode(*mode);
        h.set_uid(0);
        h.set_gid(0);
        h.set_mtime(0);
        h.set_cksum();
        b.append_data(&mut h, format!("{root}/{path}"), data.as_slice())
            .unwrap();
    }
    gzip(&b.into_inner().unwrap())
}

pub fn gzip(raw: &[u8]) -> Vec<u8> {
    let mut e = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast());
    e.write_all(raw).unwrap();
    e.finish().unwrap()
}

/// Una entrada de tar a pelo, para armar archivos inseguros que `tar::Builder` no deja crear.
pub fn raw_tar(entries: &[(&str, tar::EntryType, &str, &[u8])]) -> Vec<u8> {
    let mut out = Vec::new();
    for (name, ty, link, data) in entries {
        let mut h = tar::Header::new_gnu();
        h.set_entry_type(*ty);
        h.set_size(data.len() as u64);
        h.set_mode(0o644);
        {
            let old = h.as_old_mut();
            old.name[..name.len()].copy_from_slice(name.as_bytes());
            old.linkname[..link.len()].copy_from_slice(link.as_bytes());
        }
        h.set_cksum();
        out.extend_from_slice(h.as_bytes());
        out.extend_from_slice(data);
        out.resize(out.len().div_ceil(512) * 512, 0);
    }
    out.extend_from_slice(&[0u8; 1024]);
    gzip(&out)
}

/// Escribe el paquete de `spec` en `dir` (un origen de carpeta): archivo, manifiesto, `index.json`
/// y, con `seal`, `SHA256SUMS` (y firma). Devuelve el manifiesto como JSON para retocarlo.
pub fn write_package(dir: &Path, spec: &Spec) -> serde_json::Value {
    std::fs::create_dir_all(dir).unwrap();
    let tree = spec.tree();
    let archive = targz(&spec.root(), &tree);
    std::fs::write(dir.join(spec.archive_name()), &archive).unwrap();
    let files: Vec<_> = tree
        .iter()
        .map(|(p, (c, m))| {
            serde_json::json!({"path": p, "sha256": sha256_hex(c), "mode": format!("{m:o}")})
        })
        .collect();
    let manifest = serde_json::json!({
        "format": 1, "name": "mole", "version": spec.version, "os": spec.os, "arch": spec.arch,
        "mole": {"upstream": "https://github.com/tw93/Mole", "version": spec.mole_version,
                 "ref": "V0.8.0-linux", "commit": "ad94984393f328100a1f9ba7dcb0d1dcdcd44782",
                 "tagged": spec.tagged},
        "build_rev": spec.build_rev,
        "patches": spec.patches.iter().map(|n| serde_json::json!({"name": n, "sha256": sha256_hex(n.as_bytes())})).collect::<Vec<_>>(),
        "schema_compat": {"min": spec.schema_min, "max": spec.schema_max},
        "min_crewdeck": spec.min_crewdeck,
        "archive": {"name": spec.archive_name(), "sha256": sha256_hex(&archive), "size": archive.len()},
        "root": spec.root(), "entrypoint": "mo", "files": files,
        "source": {"name": "x-src.tar.gz", "sha256": sha256_hex(b"x")},
        "license": "GPL-3.0", "built_at": spec.built_at, "campo_desconocido": 1
    });
    write_manifest(dir, spec, &manifest);
    manifest
}

/// Escribe `manifest` (y el `index.json` que lo apunta) en `dir`.
pub fn write_manifest(dir: &Path, spec: &Spec, manifest: &serde_json::Value) {
    std::fs::write(
        dir.join(spec.manifest_name()),
        serde_json::to_vec_pretty(manifest).unwrap(),
    )
    .unwrap();
    let index = serde_json::json!({
        "format": 1, "os": spec.os, "version": spec.version,
        "packages": [{"arch": spec.arch, "manifest": spec.manifest_name()}]
    });
    std::fs::write(
        dir.join("index.json"),
        serde_json::to_vec_pretty(&index).unwrap(),
    )
    .unwrap();
}

/// `SHA256SUMS` de todos los ficheros de `dir` (menos él y su firma) y, con `key`, la firma.
pub fn seal(dir: &Path, key: Option<&Key>) {
    let mut lines = Vec::new();
    let mut names: Vec<_> = std::fs::read_dir(dir)
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .filter(|n| !n.starts_with("SHA256SUMS"))
        .collect();
    names.sort();
    for n in names {
        lines.push(format!(
            "{}  {n}",
            sha256_hex(&std::fs::read(dir.join(&n)).unwrap())
        ));
    }
    let sums = lines.join("\n") + "\n";
    std::fs::write(dir.join("SHA256SUMS"), &sums).unwrap();
    let _ = std::fs::remove_file(dir.join("SHA256SUMS.minisig"));
    if let Some(k) = key {
        std::fs::write(dir.join("SHA256SUMS.minisig"), k.sign(sums.as_bytes())).unwrap();
    }
}

/// Paquete sellado en `<root>/<name>/`.
pub fn package(root: &Path, name: &str, spec: &Spec, key: Option<&Key>) -> PathBuf {
    let dir = root.join(name);
    write_package(&dir, spec);
    seal(&dir, key);
    dir
}

// ---------------------------------------------------------------------------------------------
// Servidor HTTP mínimo (solo 127.0.0.1)

pub struct Reply {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Reply {
    pub fn ok(body: Vec<u8>) -> Reply {
        Reply {
            status: 200,
            headers: vec![],
            body,
        }
    }

    pub fn status(status: u16) -> Reply {
        Reply {
            status,
            headers: vec![],
            body: vec![],
        }
    }

    pub fn with(mut self, k: &str, v: &str) -> Reply {
        self.headers.push((k.to_string(), v.to_string()));
        self
    }
}

#[derive(Clone, Debug)]
pub struct Seen {
    pub path: String,
    pub authorization: Option<String>,
    pub accept: Option<String>,
}

pub struct Server {
    pub port: u16,
    pub seen: Arc<Mutex<Vec<Seen>>>,
}

impl Server {
    pub fn start(handler: impl Fn(&str) -> Reply + Send + Sync + 'static) -> Server {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let seen = Arc::new(Mutex::new(Vec::new()));
        let log = Arc::clone(&seen);
        let handler = Arc::new(handler);
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let Ok(mut s) = stream else { continue };
                let (log, handler) = (Arc::clone(&log), Arc::clone(&handler));
                std::thread::spawn(move || {
                    let mut buf = Vec::new();
                    let mut chunk = [0u8; 1024];
                    while !buf.windows(4).any(|w| w == b"\r\n\r\n") {
                        match s.read(&mut chunk) {
                            Ok(0) | Err(_) => return,
                            Ok(n) => buf.extend_from_slice(&chunk[..n]),
                        }
                    }
                    let text = String::from_utf8_lossy(&buf).into_owned();
                    let mut lines = text.lines();
                    let path = lines
                        .next()
                        .and_then(|l| l.split(' ').nth(1))
                        .unwrap_or("/")
                        .to_string();
                    let header = |name: &str| {
                        text.lines().find_map(|l| {
                            let (k, v) = l.split_once(':')?;
                            k.eq_ignore_ascii_case(name).then(|| v.trim().to_string())
                        })
                    };
                    log.lock().unwrap().push(Seen {
                        path: path.clone(),
                        authorization: header("authorization"),
                        accept: header("accept"),
                    });
                    let r = handler(&path);
                    // `X-Declare-Length`: anuncia más bytes de los que envía (descarga cortada).
                    let declared = r
                        .headers
                        .iter()
                        .find(|(k, _)| k == "X-Declare-Length")
                        .and_then(|(_, v)| v.parse::<usize>().ok())
                        .unwrap_or(r.body.len());
                    let mut out = format!(
                        "HTTP/1.1 {} X\r\nContent-Length: {declared}\r\nConnection: close\r\n",
                        r.status
                    );
                    for (k, v) in r.headers.iter().filter(|(k, _)| k != "X-Declare-Length") {
                        out += &format!("{k}: {v}\r\n");
                    }
                    out += "\r\n";
                    let _ = s.write_all(out.as_bytes());
                    let _ = s.write_all(&r.body);
                });
            }
        });
        Server { port, seen }
    }

    pub fn url(&self) -> String {
        format!("http://127.0.0.1:{}", self.port)
    }

    pub fn paths(&self) -> Vec<String> {
        self.seen
            .lock()
            .unwrap()
            .iter()
            .map(|s| s.path.clone())
            .collect()
    }

    pub fn auth_headers(&self) -> Vec<Option<String>> {
        self.seen
            .lock()
            .unwrap()
            .iter()
            .map(|s| s.authorization.clone())
            .collect()
    }
}

/// Sirve una carpeta (como `python3 -m http.server`).
pub fn serve_dir(dir: &Path) -> Server {
    let dir = dir.to_path_buf();
    Server::start(move |path| {
        let name = path.trim_start_matches('/');
        if name.contains('/') || name.contains("..") {
            return Reply::status(404);
        }
        match std::fs::read(dir.join(name)) {
            Ok(b) => Reply::ok(b),
            Err(_) => Reply::status(404),
        }
    })
}
