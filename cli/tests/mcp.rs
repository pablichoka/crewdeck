//! `crewdeck mcp` de punta a punta: se lanza el binario real, se habla JSON-RPC por stdio y `mo`
//! es un script falso que sirve las muestras de `contracts/samples/linux/debian-arm64`.
//! Cada prueba usa su propio `HOME` (nada toca la máquina) y, al cerrar, comprueba que todo lo
//! que salió por stdout era JSON-RPC.

use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError};
use std::time::{Duration, Instant};

const WAIT: Duration = Duration::from_secs(20);

struct Sandbox {
    root: PathBuf,
}

impl Sandbox {
    fn new(tag: &str) -> Sandbox {
        let root = std::fs::canonicalize(std::env::temp_dir())
            .unwrap()
            .join(format!("crewdeck-mcp-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(root.join("home")).unwrap();
        let s = Sandbox { root };
        s.write_mo();
        s
    }

    fn home(&self) -> PathBuf {
        self.root.join("home")
    }

    fn data(&self) -> PathBuf {
        self.home().join(".local/share/crewdeck")
    }

    fn log(&self) -> String {
        std::fs::read_to_string(self.root.join("mo.log")).unwrap_or_default()
    }

    fn audit(&self) -> String {
        std::fs::read_to_string(self.data().join("mcp-audit.log")).unwrap_or_default()
    }

    fn pidfile(&self) -> PathBuf {
        self.root.join("slow.pid")
    }

    fn samples() -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../contracts/samples/linux/debian-arm64")
    }

    /// `mo` falso: registra los argumentos y sirve las muestras. `analyze` responde con
    /// `<root>/analyze-<nombre>.json` si existe y, si no, con un directorio vacío; una ruta
    /// que contiene `slow` deja un nieto dormido (para comprobar que se mata el grupo).
    fn write_mo(&self) {
        let s = Self::samples();
        let s = s.display();
        let root = self.root.display();
        let script = format!(
            r#"#!/bin/sh
echo "$@" >> "{root}/mo.log"
case "$1" in
status) cat "{s}/status-json/notty.stdout";;
analyze)
  p="$3"
  case "$p" in
    *slow*) ( sleep 60 & echo $! > "{root}/slow.pid"; wait ); exit 0;;
  esac
  f="{root}/analyze-$(basename "$p").json"
  if [ -f "$f" ]; then cat "$f"; else
    printf '{{"scan_status":"complete","path":"%s","overview":false,"entries":[],"total_size":0,"total_files":0,"large_files":[]}}' "$p"
  fi;;
clean|optimize)
  case "$*" in
    *--dry-run*) cat "{s}/$1-json/notty.stdout";;
    *) [ -f "{root}/apply_sleep" ] && sleep "$(cat "{root}/apply_sleep")"; cat "{s}/$1-json/real.stdout";;
  esac;;
uninstall) cat "{s}/uninstall-list/notty.stdout";;
*) echo "mo falso: argumentos inesperados: $*" >&2; exit 99;;
esac
"#
        );
        let mo = self.root.join("mo");
        std::fs::write(&mo, script).unwrap();
        std::fs::set_permissions(&mo, std::fs::Permissions::from_mode(0o755)).unwrap();
    }

    fn analyze_fixture(&self, name: &str, body: &Value) {
        std::fs::write(
            self.root.join(format!("analyze-{name}.json")),
            body.to_string(),
        )
        .unwrap();
    }

    fn spawn(&self, config: &str) -> Server {
        let cfg = self.root.join("config.toml");
        std::fs::write(&cfg, config).unwrap();
        let stderr = std::fs::File::create(self.root.join("stderr.txt")).unwrap();
        let child = Command::new(env!("CARGO_BIN_EXE_crewdeck"))
            .args(["--config", cfg.to_str().unwrap(), "mcp"])
            .env("HOME", self.home())
            .env_remove("XDG_DATA_HOME")
            .env_remove("XDG_CONFIG_HOME")
            .env("CREWDECK_MOLE", self.root.join("mo"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(stderr)
            .spawn()
            .unwrap();
        Server::new(child)
    }
}

impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.root);
    }
}

struct Server {
    child: Child,
    stdin: Option<ChildStdin>,
    rx: Receiver<String>,
    seen: Vec<String>,
    next_id: u64,
}

impl Server {
    fn new(mut child: Child) -> Server {
        let stdin = child.stdin.take();
        let stdout = child.stdout.take().unwrap();
        let (tx, rx) = mpsc::channel();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                if tx.send(line).is_err() {
                    break;
                }
            }
        });
        Server {
            child,
            stdin,
            rx,
            seen: Vec::new(),
            next_id: 1,
        }
    }

    fn send_raw(&mut self, line: &str) {
        let s = self.stdin.as_mut().unwrap();
        writeln!(s, "{line}").unwrap();
        s.flush().unwrap();
    }

    fn send(&mut self, v: &Value) {
        self.send_raw(&v.to_string());
    }

    fn recv_within(&mut self, d: Duration) -> Option<Value> {
        match self.rx.recv_timeout(d) {
            Ok(l) => {
                self.seen.push(l.clone());
                Some(
                    serde_json::from_str(&l)
                        .unwrap_or_else(|e| panic!("stdout no es JSON ({e}): {l}")),
                )
            }
            Err(RecvTimeoutError::Timeout | RecvTimeoutError::Disconnected) => None,
        }
    }

    fn recv(&mut self) -> Value {
        self.recv_within(WAIT)
            .expect("el servidor no respondió a tiempo")
    }

    fn request(&mut self, method: &str, params: Value) -> Value {
        let id = self.next_id;
        self.next_id += 1;
        self.send(&json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params}));
        self.await_id(&json!(id))
    }

    fn await_id(&mut self, id: &Value) -> Value {
        loop {
            let m = self.recv();
            if &m["id"] == id {
                return m;
            }
        }
    }

    fn initialize(&mut self) -> Value {
        let r = self.request(
            "initialize",
            json!({"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "test", "version": "0"}}),
        );
        self.send(&json!({"jsonrpc": "2.0", "method": "notifications/initialized"}));
        r
    }

    /// `result` de un `tools/call` (falla si hubo error de protocolo).
    fn call(&mut self, name: &str, args: Value) -> Value {
        let r = self.request("tools/call", json!({"name": name, "arguments": args}));
        assert!(r.get("error").is_none(), "error de protocolo: {r}");
        r["result"].clone()
    }

    fn wait_exit(&mut self) {
        let start = Instant::now();
        let status = loop {
            if let Some(s) = self.child.try_wait().unwrap() {
                break s;
            }
            assert!(start.elapsed() < WAIT, "no terminó");
            std::thread::sleep(Duration::from_millis(20));
        };
        assert!(status.success(), "salida {status:?}");
    }

    /// Cierra stdin, espera una salida limpia y comprueba que stdout era solo JSON-RPC.
    fn finish(mut self) {
        drop(self.stdin.take());
        self.wait_exit();
        while self.recv_within(Duration::from_millis(200)).is_some() {}
        for l in &self.seen {
            let v: Value = serde_json::from_str(l).unwrap_or_else(|e| panic!("{e}: {l}"));
            assert_eq!(v["jsonrpc"], "2.0", "{l}");
        }
    }
}

fn text(r: &Value) -> String {
    r["content"][0]["text"]
        .as_str()
        .unwrap_or_default()
        .to_string()
}

fn tool_names(s: &mut Server) -> Vec<String> {
    let r = s.request("tools/list", json!({}));
    r["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["name"].as_str().unwrap().to_string())
        .collect()
}

fn alive(pid: u32) -> bool {
    // En Linux un huérfano sin recoger (PID 1 sin init) queda zombi: eso ya no corre.
    if let Ok(stat) = std::fs::read_to_string(format!("/proc/{pid}/stat")) {
        return !stat.rsplit(") ").next().unwrap_or("").starts_with('Z');
    }
    Command::new("kill")
        .args(["-0", &pid.to_string()])
        .stderr(Stdio::null())
        .status()
        .is_ok_and(|s| s.success())
}

fn wait_for_pid(sb: &Sandbox) -> u32 {
    let start = Instant::now();
    loop {
        if let Ok(t) = std::fs::read_to_string(sb.pidfile()) {
            if let Ok(p) = t.trim().parse() {
                return p;
            }
        }
        assert!(start.elapsed() < WAIT, "mo falso no arrancó");
        std::thread::sleep(Duration::from_millis(20));
    }
}

fn wait_dead(pid: u32) {
    let start = Instant::now();
    while alive(pid) {
        assert!(start.elapsed() < WAIT, "el grupo de mo sigue vivo");
        std::thread::sleep(Duration::from_millis(50));
    }
}

// ---------------------------------------------------------------------------------------------

#[test]
fn handshake_negotiates_versions_and_answers_ping() {
    let sb = Sandbox::new("hs");
    let mut s = sb.spawn("");
    let r = s.initialize();
    assert_eq!(r["result"]["protocolVersion"], "2025-11-25");
    assert_eq!(r["result"]["serverInfo"]["name"], "crewdeck");
    assert_eq!(r["result"]["_meta"]["crewdeck"]["mcp_schema_version"], 1);
    assert_eq!(
        r["result"]["_meta"]["crewdeck"]["contract_schema_version"],
        1
    );
    assert!(r["result"]["capabilities"]["tools"].is_object());
    assert!(r["result"]["capabilities"].get("resources").is_none());
    // Solo se anuncian versiones sin lotes JSON-RPC (>= 2025-06-18): las anteriores los admiten y
    // este servidor no, así que se responde la más reciente y el cliente decide.
    for (asked, expected) in [
        ("2025-06-18", "2025-06-18"),
        ("2025-03-26", "2025-11-25"),
        ("2024-11-05", "2025-11-25"),
        ("1999-01-01", "2025-11-25"),
    ] {
        let r = s.request(
            "initialize",
            json!({"protocolVersion": asked, "capabilities": {}}),
        );
        assert_eq!(r["result"]["protocolVersion"], expected, "{asked}");
    }
    let r = s.request("initialize", json!({}));
    assert_eq!(r["error"]["code"], -32602);
    let r = s.request("ping", json!({}));
    assert_eq!(r["result"], json!({}));
    s.finish();
}

#[test]
fn tools_list_hides_apply_unless_allowed() {
    let sb = Sandbox::new("list");
    let mut s = sb.spawn("");
    s.initialize();
    let names = tool_names(&mut s);
    assert_eq!(
        names,
        [
            "crewdeck_status",
            "crewdeck_analyze",
            "crewdeck_clean_preview",
            "crewdeck_optimize_preview",
            "crewdeck_software_list",
            "crewdeck_core_status",
            "crewdeck_doctor",
            "crewdeck_filetype"
        ]
    );
    let r = s.request("tools/list", json!({}));
    for t in r["result"]["tools"].as_array().unwrap() {
        assert_eq!(t["annotations"]["readOnlyHint"], true);
        assert_eq!(t["annotations"]["destructiveHint"], false);
        assert_eq!(t["inputSchema"]["type"], "object");
        assert!(t["description"].as_str().unwrap().len() > 40);
    }
    let r = s.request(
        "tools/call",
        json!({"name": "crewdeck_clean_apply", "arguments": {}}),
    );
    assert_eq!(r["error"]["code"], -32602, "{r}");
    s.finish();

    let mut s = sb.spawn("[mcp]\nallow_apply = true\n");
    s.initialize();
    let names = tool_names(&mut s);
    assert_eq!(names.len(), 10);
    let r = s.request("tools/list", json!({}));
    for t in r["result"]["tools"].as_array().unwrap() {
        let apply = t["name"].as_str().unwrap().ends_with("_apply");
        assert_eq!(t["annotations"]["destructiveHint"], apply);
        assert_eq!(t["annotations"]["readOnlyHint"], !apply);
    }
    s.finish();
}

#[test]
fn read_tools_return_contract_v1_envelopes() {
    let sb = Sandbox::new("read");
    std::fs::create_dir_all(sb.home().join("proyectos")).unwrap();
    std::fs::write(sb.home().join("foto.png"), b"\x89PNG").unwrap();
    let mut s = sb.spawn("");
    s.initialize();

    for (tool, args, kind) in [
        ("crewdeck_status", json!({}), "status"),
        ("crewdeck_analyze", json!({"path": "proyectos"}), "analyze"),
        ("crewdeck_clean_preview", json!({}), "clean"),
        ("crewdeck_optimize_preview", json!({}), "optimize"),
        ("crewdeck_software_list", json!({}), "software"),
        ("crewdeck_core_status", json!({}), "core_status"),
        ("crewdeck_doctor", json!({}), "doctor"),
    ] {
        let r = s.call(tool, args);
        assert_eq!(r["isError"], false, "{tool}: {r}");
        let c = &r["structuredContent"];
        assert_eq!(c["schema_version"], 1, "{tool}");
        assert_eq!(c["kind"], kind, "{tool}");
        assert!(c["data"].is_object(), "{tool}: {c}");
        assert!(
            !text(&r).is_empty() && text(&r).len() < 400,
            "{tool}: {}",
            text(&r)
        );
        assert!(c.get("mcp").is_none(), "{tool}: sin apply no hay `mcp`");
    }
    let r = s.call("crewdeck_status", json!({}));
    assert_eq!(r["structuredContent"]["backend"], "mole");
    assert!(r["structuredContent"]["data"]["hardware"].is_object());
    let r = s.call("crewdeck_clean_preview", json!({}));
    assert_eq!(r["structuredContent"]["data"]["mode"], "preview");
    assert!(
        r["structuredContent"]["data"]["items"]
            .as_array()
            .unwrap()
            .len()
            > 1
    );
    let r = s.call("crewdeck_software_list", json!({}));
    assert!(r["structuredContent"]["data"]["items"][0]["id"]
        .as_str()
        .unwrap()
        .starts_with("app:"));

    // Nada de lo anterior llamó a `mo` con orden destructiva.
    let log = sb.log();
    assert!(log.contains("clean --dry-run --json") && log.contains("optimize --dry-run --json"));
    assert!(!log
        .lines()
        .any(|l| l.starts_with("clean --json") || l.starts_with("optimize --json")));
    s.finish();
}

#[test]
fn filetype_classifies_extension_and_path() {
    let sb = Sandbox::new("ft");
    std::fs::write(sb.home().join("foto.png"), b"\x89PNG").unwrap();
    std::fs::write(sb.home().join("sin-extension"), b"%PDF-1.7 ...").unwrap();
    std::fs::create_dir_all(sb.home().join(".ssh")).unwrap();
    std::fs::write(sb.home().join(".ssh/config"), b"%PDF-1.7 secreto").unwrap();
    let mut s = sb.spawn("");
    s.initialize();
    let cat = |r: &Value| {
        r["structuredContent"]["data"]["kind"]["category"]
            .as_str()
            .unwrap()
            .to_string()
    };

    let r = s.call("crewdeck_filetype", json!({"extension": ".PNG"}));
    assert_eq!(cat(&r), "image", "{r}");
    assert_eq!(r["structuredContent"]["kind"], "filetype");
    let r = s.call("crewdeck_filetype", json!({"path": "foto.png"}));
    assert_eq!(cat(&r), "image");
    assert_eq!(r["structuredContent"]["data"]["kind"]["extension"], "png");
    // La firma de los primeros bytes de un fichero normal también cuenta...
    let r = s.call("crewdeck_filetype", json!({"path": "~/sin-extension"}));
    assert_eq!(cat(&r), "document");
    // ...pero no se lee nada de las rutas sensibles.
    let r = s.call("crewdeck_filetype", json!({"path": "~/.ssh/config"}));
    assert_ne!(cat(&r), "document");
    let r = s.call("crewdeck_filetype", json!({"path": "proyectos/"}));
    assert_eq!(r["structuredContent"]["data"]["is_dir"], true);

    for args in [
        json!({}),
        json!({"path": "a", "extension": "b"}),
        json!({"extension": "a b"}),
        json!({"extension": 5}),
    ] {
        let r = s.call("crewdeck_filetype", args.clone());
        assert_eq!(r["isError"], true, "{args}: {r}");
        assert_eq!(r["structuredContent"]["kind"], "error");
    }
    s.finish();
}

#[test]
fn analyze_depth_expands_largest_subdirectories_only() {
    let sb = Sandbox::new("depth");
    let home = sb.home();
    for d in ["a", "b/c", ".ssh"] {
        std::fs::create_dir_all(home.join(d)).unwrap();
    }
    let entry = |p: &Path, size: u64| {
        json!({"scan_status": "complete", "name": p.file_name().unwrap().to_str().unwrap(),
               "path": p.to_str().unwrap(), "size": size, "is_dir": true})
    };
    let top = json!({"scan_status": "complete", "path": home.to_str().unwrap(), "overview": false,
        "entries": [entry(&home.join("a"), 10), entry(&home.join("b"), 500), entry(&home.join(".ssh"), 900)],
        "total_size": 1410, "total_files": 3, "large_files": []});
    sb.analyze_fixture(home.file_name().unwrap().to_str().unwrap(), &top);
    let b = json!({"scan_status": "complete", "path": home.join("b").to_str().unwrap(), "overview": false,
        "entries": [entry(&home.join("b/c"), 400)], "total_size": 500, "total_files": 1, "large_files": []});
    sb.analyze_fixture("b", &b);

    let mut s = sb.spawn("");
    s.initialize();
    let r = s.call("crewdeck_analyze", json!({"path": "~"}));
    assert_eq!(r["isError"], false, "{r}");
    assert!(r["structuredContent"]["data"]["entries"][0]
        .get("children")
        .is_none());

    let r = s.call("crewdeck_analyze", json!({"path": "~", "depth": 3}));
    let entries = r["structuredContent"]["data"]["entries"]
        .as_array()
        .unwrap();
    let by = |n: &str| entries.iter().find(|e| e["name"] == n).unwrap();
    assert_eq!(by("b")["children"][0]["name"], "c");
    assert_eq!(by("b")["children"][0]["children"], json!([]));
    assert_eq!(by("a")["children"], json!([]));
    // `.ssh` aparece con nombre y tamaño, pero no se entra en ella.
    assert_eq!(by(".ssh")["size_bytes"], 900);
    assert!(by(".ssh").get("children").is_none());
    assert!(!sb.log().contains(".ssh"), "{}", sb.log());

    let r = s.call("crewdeck_analyze", json!({"path": "~", "depth": 4}));
    assert_eq!(r["isError"], true);
    s.finish();
}

#[test]
fn links_are_resolved_before_the_blocklist_in_every_path_tool() {
    use std::os::unix::fs::symlink;
    let sb = Sandbox::new("links");
    let home = sb.home();
    std::fs::create_dir_all(home.join(".ssh")).unwrap();
    std::fs::write(home.join(".ssh/notes"), b"%PDF-1.7 secreto").unwrap();
    std::fs::write(home.join("normal"), b"%PDF-1.7 normal").unwrap();
    symlink(home.join(".ssh"), home.join("atajo")).unwrap();
    symlink(".ssh/notes", home.join("ficha")).unwrap();
    symlink("ficha", home.join("cadena")).unwrap();
    symlink("atajo", home.join("cadena-dir")).unwrap();
    symlink("normal", home.join("enlace-normal")).unwrap();
    symlink("no-existe", home.join("roto")).unwrap();
    let mut s = sb.spawn("");
    s.initialize();
    let cat = |r: &Value| {
        r["structuredContent"]["data"]["kind"]["category"]
            .as_str()
            .unwrap()
            .to_string()
    };

    // La firma del fichero (PDF = document) solo sale si de verdad se lee: tras un enlace a una
    // ruta bloqueada no se lee, ni por directorio, ni por fichero, ni encadenado.
    for p in [
        "atajo/notes",
        "~/atajo/notes",
        "ficha",
        "cadena",
        "cadena-dir/notes",
    ] {
        let r = s.call("crewdeck_filetype", json!({"path": p}));
        assert_ne!(cat(&r), "document", "{p}: {r}");
    }
    // Un enlace a un fichero normal sí se sigue.
    let r = s.call("crewdeck_filetype", json!({"path": "enlace-normal"}));
    assert_eq!(cat(&r), "document", "{r}");
    // Un enlace roto no falla: se clasifica por el nombre.
    let r = s.call("crewdeck_filetype", json!({"path": "roto"}));
    assert_eq!(r["isError"], false, "{r}");
    assert_ne!(cat(&r), "document");

    // `analyze` rechaza los mismos enlaces y los rotos; `mo` no llega a lanzarse.
    for p in [
        "atajo",
        "ficha",
        "cadena",
        "cadena-dir",
        "atajo/notes",
        "roto",
    ] {
        let r = s.call("crewdeck_analyze", json!({"path": p}));
        assert_eq!(r["isError"], true, "{p}: {r}");
    }
    assert!(!sb.log().contains("analyze"), "{}", sb.log());
    s.finish();
}

#[test]
fn cancelling_an_unknown_id_does_not_discard_a_later_request() {
    let sb = Sandbox::new("cancel-unknown");
    let mut s = sb.spawn("");
    s.initialize();
    let id = s.next_id;
    s.next_id += 1;
    // Nadie pidió `id` todavía: la cancelación se ignora.
    s.send(&json!({"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":id}}));
    s.send(&json!({"jsonrpc":"2.0","id":id,"method":"tools/call",
        "params":{"name":"crewdeck_status","arguments":{}}}));
    let r = s.await_id(&json!(id));
    assert_eq!(r["result"]["isError"], false, "{r}");
    s.finish();
}

#[test]
fn cancelling_a_queued_call_drops_it_without_response() {
    let sb = Sandbox::new("cancel-queued");
    std::fs::create_dir_all(sb.home().join("slow")).unwrap();
    let mut s = sb.spawn("");
    s.initialize();
    let slow = s.next_id;
    let queued = s.next_id + 1;
    s.next_id += 2;
    s.send(&json!({"jsonrpc":"2.0","id":slow,"method":"tools/call",
        "params":{"name":"crewdeck_analyze","arguments":{"path":"slow"}}}));
    let pid = wait_for_pid(&sb);
    s.send(&json!({"jsonrpc":"2.0","id":queued,"method":"tools/call",
        "params":{"name":"crewdeck_status","arguments":{}}}));
    s.send(
        &json!({"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":queued}}),
    );
    s.send(
        &json!({"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":slow}}),
    );
    wait_dead(pid);
    let ping = s.next_id;
    s.next_id += 1;
    s.send(&json!({"jsonrpc":"2.0","id":ping,"method":"ping"}));
    loop {
        let m = s.recv();
        assert_ne!(
            m["id"],
            json!(queued),
            "respuesta a una llamada cancelada: {m}"
        );
        assert_ne!(
            m["id"],
            json!(slow),
            "respuesta a una llamada cancelada: {m}"
        );
        if m["id"] == json!(ping) {
            break;
        }
    }
    assert!(!sb.log().contains("status"), "{}", sb.log());
    s.finish();
}

#[test]
fn bad_input_gets_the_right_errors() {
    let sb = Sandbox::new("errors");
    let home = sb.home();
    std::fs::create_dir_all(home.join(".ssh")).unwrap();
    std::fs::create_dir_all(home.join(".config/crewdeck")).unwrap();
    std::fs::create_dir_all(home.join("ok")).unwrap();
    std::os::unix::fs::symlink("/", home.join("raiz")).unwrap();
    let mut s = sb.spawn("");
    s.initialize();

    s.send_raw("{esto no es json");
    let r = s.recv();
    assert_eq!(
        (r["error"]["code"].clone(), r["id"].clone()),
        (json!(-32700), Value::Null)
    );
    s.send_raw("[1,2]");
    assert_eq!(s.recv()["error"]["code"], -32600);
    s.send_raw("42");
    assert_eq!(s.recv()["error"]["code"], -32600);
    s.send_raw(r#"{"jsonrpc":"1.0","id":7,"method":"ping"}"#);
    let r = s.recv();
    assert_eq!(
        (r["error"]["code"].clone(), r["id"].clone()),
        (json!(-32600), json!(7))
    );
    s.send_raw(r#"{"jsonrpc":"2.0","id":8,"method":"nope/nada"}"#);
    let r = s.recv();
    assert_eq!(
        (r["error"]["code"].clone(), r["id"].clone()),
        (json!(-32601), json!(8))
    );
    // Una notificación desconocida no recibe respuesta: el siguiente mensaje es el ping.
    s.send_raw(r#"{"jsonrpc":"2.0","method":"notifications/nada"}"#);
    let r = s.request("ping", json!({}));
    assert_eq!(r["result"], json!({}));

    for p in [
        json!({}),
        json!({"name": 5}),
        json!({"name": "no_existe"}),
        json!({"name": "crewdeck_status", "arguments": [1]}),
    ] {
        let r = s.request("tools/call", p.clone());
        assert_eq!(r["error"]["code"], -32602, "{p}: {r}");
    }

    // Argumentos inválidos: error de la herramienta (`isError`), no de protocolo.
    for (args, needle) in [
        (json!({}), "obligatorio"),
        (json!({"path": 5}), "texto"),
        (json!({"path": "ok", "extra": 1}), "desconocido"),
        (json!({"path": "ok", "depth": "2"}), "entero"),
        (json!({"path": ""}), "al menos"),
    ] {
        let r = s.call("crewdeck_analyze", args.clone());
        assert_eq!(r["isError"], true, "{args}");
        assert!(text(&r).contains(needle), "{args}: {}", text(&r));
        assert_eq!(r["structuredContent"]["error"]["kind"], "usage");
    }
    let r = s.call("crewdeck_status", json!({"x": 1}));
    assert_eq!(r["isError"], true);

    // Rutas prohibidas o inexistentes: `mo` no llega a ejecutarse.
    for (p, needle) in [
        ("~/.ssh", "bloqueada"),
        (".config/crewdeck", "bloqueada"),
        ("ok/../.ssh", "bloqueada"),
        ("../fuera", "sale de $HOME"),
        ("ok/../../fuera", "sale de $HOME"),
        ("raiz", "fuera de $HOME"),
        ("no-existe", "no existe"),
        ("/etc/ssh", "bloqueada"),
    ] {
        let r = s.call("crewdeck_analyze", json!({"path": p}));
        assert_eq!(r["isError"], true, "{p}: {r}");
        assert!(text(&r).contains(needle), "{p}: {}", text(&r));
    }
    let abs = home.join(".ssh");
    let r = s.call("crewdeck_analyze", json!({"path": abs.to_str().unwrap()}));
    assert_eq!(r["isError"], true);
    assert!(!sb.log().contains("analyze"), "{}", sb.log());

    // Una petición enorme se rechaza y el servidor sigue vivo.
    let big = "x".repeat(1024 * 1024 + 10);
    s.send_raw(&format!(
        r#"{{"jsonrpc":"2.0","id":99,"method":"ping","params":{{"a":"{big}"}}}}"#
    ));
    assert_eq!(s.recv()["error"]["code"], -32600);
    let r = s.request("ping", json!({}));
    assert_eq!(r["result"], json!({}));
    s.finish();
}

#[test]
fn backend_failure_is_a_tool_error() {
    let sb = Sandbox::new("nomo");
    std::fs::remove_file(sb.root.join("mo")).unwrap();
    let mut s = sb.spawn("");
    s.initialize();
    let r = s.call("crewdeck_status", json!({}));
    assert_eq!(r["isError"], true);
    assert_eq!(
        r["structuredContent"]["error"]["kind"],
        "backend_unavailable"
    );
    s.finish();
}

#[test]
fn long_lists_are_truncated_with_an_indicator() {
    let sb = Sandbox::new("trunc");
    let mut s = sb.spawn("[mcp]\nmax_items = 2\n");
    s.initialize();
    let r = s.call("crewdeck_clean_preview", json!({}));
    let c = &r["structuredContent"];
    assert_eq!(c["data"]["items"].as_array().unwrap().len(), 2);
    let t = c["mcp"]["truncated"][0].clone();
    assert_eq!(t["path"], "data.items");
    assert_eq!(t["shown"], 2);
    assert!(t["total"].as_u64().unwrap() > 2);
    assert!(text(&r).contains("recortadas"));
    s.finish();
}

#[test]
fn apply_needs_preview_confirmation_and_is_single_use() {
    let sb = Sandbox::new("apply");
    let mut s = sb.spawn("[mcp]\nallow_apply = true\n");
    s.initialize();
    let applied = |sb: &Sandbox| sb.log().lines().filter(|l| *l == "clean --json").count();

    // Sin preview_id / sin confirm / confirm distinto / id desconocido.
    for args in [
        json!({}),
        json!({"preview_id": "pv_x"}),
        json!({"preview_id": "pv_x", "confirm": "aplicar"}),
        json!({"preview_id": "pv_x", "confirm": "APLICAR"}),
    ] {
        let r = s.call("crewdeck_clean_apply", args.clone());
        assert_eq!(r["isError"], true, "{args}");
        assert_eq!(r["structuredContent"]["error"]["kind"], "usage");
    }
    assert_eq!(applied(&sb), 0);

    let p = s.call("crewdeck_clean_preview", json!({}));
    let meta = p["structuredContent"]["mcp"]["preview"].clone();
    let id = meta["preview_id"].as_str().unwrap().to_string();
    assert_eq!(meta["expires_in_seconds"], 1800);
    assert_eq!(meta["apply_tool"], "crewdeck_clean_apply");
    assert_eq!(meta["confirm"], "APLICAR");
    assert!(text(&p).contains(&id));

    // La vista previa de otro comando no vale; confirm mal tampoco, y no la gasta.
    let o = s.call("crewdeck_optimize_preview", json!({}));
    let other = o["structuredContent"]["mcp"]["preview"]["preview_id"]
        .as_str()
        .unwrap()
        .to_string();
    let r = s.call(
        "crewdeck_clean_apply",
        json!({"preview_id": other, "confirm": "APLICAR"}),
    );
    assert_eq!(r["isError"], true);
    assert!(text(&r).contains("otro comando"), "{}", text(&r));
    let r = s.call(
        "crewdeck_clean_apply",
        json!({"preview_id": id, "confirm": "si"}),
    );
    assert_eq!(r["isError"], true);
    assert_eq!(applied(&sb), 0);

    let r = s.call(
        "crewdeck_clean_apply",
        json!({"preview_id": id, "confirm": "APLICAR"}),
    );
    assert_eq!(r["isError"], false, "{r}");
    assert_eq!(r["structuredContent"]["kind"], "clean");
    assert_eq!(r["structuredContent"]["data"]["mode"], "applied");
    assert_eq!(applied(&sb), 1);

    // Ya hecho: no se repite.
    let r = s.call(
        "crewdeck_clean_apply",
        json!({"preview_id": id, "confirm": "APLICAR"}),
    );
    assert_eq!(r["isError"], true);
    assert!(text(&r).contains("ya se aplicó"), "{}", text(&r));
    assert_eq!(applied(&sb), 1);

    // optimize_apply con su propia vista previa.
    let r = s.call(
        "crewdeck_optimize_apply",
        json!({"preview_id": other, "confirm": "APLICAR"}),
    );
    assert_eq!(r["isError"], false, "{r}");
    assert!(sb.log().lines().any(|l| l == "optimize --json"));
    s.finish();

    // Auditoría: una línea JSON por evento, sin rutas ni contenido.
    let audit = sb.audit();
    let events: Vec<Value> = audit
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    let kinds: Vec<(&str, &str)> = events
        .iter()
        .map(|e| (e["event"].as_str().unwrap(), e["tool"].as_str().unwrap()))
        .collect();
    assert!(kinds.contains(&("rejected", "crewdeck_clean_apply")));
    assert!(kinds.contains(&("started", "crewdeck_clean_apply")));
    assert!(kinds.contains(&("finished", "crewdeck_clean_apply")));
    assert!(kinds.contains(&("finished", "crewdeck_optimize_apply")));
    let fin = events
        .iter()
        .find(|e| e["event"] == "finished" && e["tool"] == "crewdeck_clean_apply")
        .unwrap();
    assert_eq!(fin["detail"]["outcome"], "ok");
    assert_eq!(fin["preview_id"], id);
    assert!(!audit.contains("/home") && !audit.contains(sb.root.to_str().unwrap()));
    let mode = std::fs::metadata(sb.data().join("mcp-audit.log"))
        .unwrap()
        .permissions()
        .mode();
    assert_eq!(mode & 0o777, 0o600);
}

#[test]
fn only_one_apply_runs_at_a_time() {
    let sb = Sandbox::new("lock");
    std::fs::write(sb.root.join("apply_sleep"), "3").unwrap();
    let cfg = "[mcp]\nallow_apply = true\n";
    let mut a = sb.spawn(cfg);
    let mut b = sb.spawn(cfg);
    a.initialize();
    b.initialize();
    let id_of = |s: &mut Server| {
        s.call("crewdeck_clean_preview", json!({}))["structuredContent"]["mcp"]["preview"]
            ["preview_id"]
            .as_str()
            .unwrap()
            .to_string()
    };
    let (ia, ib) = (id_of(&mut a), id_of(&mut b));
    let slow = a.next_id;
    a.next_id += 1;
    a.send(&json!({"jsonrpc":"2.0","id":slow,"method":"tools/call",
        "params":{"name":"crewdeck_clean_apply","arguments":{"preview_id":ia,"confirm":"APLICAR"}}}));
    // Espera a que `mo` esté aplicando de verdad.
    let start = Instant::now();
    while !sb.log().lines().any(|l| l == "clean --json") {
        assert!(start.elapsed() < WAIT);
        std::thread::sleep(Duration::from_millis(20));
    }
    let r = b.call(
        "crewdeck_clean_apply",
        json!({"preview_id": ib, "confirm": "APLICAR"}),
    );
    assert_eq!(r["isError"], true, "{r}");
    assert!(text(&r).contains("en curso"), "{}", text(&r));
    let done = a.await_id(&json!(slow));
    assert_eq!(done["result"]["isError"], false, "{done}");
    // Con el candado libre, la segunda sí puede.
    let ib2 = id_of(&mut b);
    std::fs::remove_file(sb.root.join("apply_sleep")).unwrap();
    let r = b.call(
        "crewdeck_clean_apply",
        json!({"preview_id": ib2, "confirm": "APLICAR"}),
    );
    assert_eq!(r["isError"], false, "{r}");
    a.finish();
    b.finish();
}

#[test]
fn cancelled_call_kills_the_mo_group_and_gets_no_response() {
    let sb = Sandbox::new("cancel");
    std::fs::create_dir_all(sb.home().join("slow")).unwrap();
    let mut s = sb.spawn("");
    s.initialize();
    let id = s.next_id;
    s.next_id += 1;
    s.send(&json!({"jsonrpc":"2.0","id":id,"method":"tools/call",
        "params":{"name":"crewdeck_analyze","arguments":{"path":"slow"}}}));
    let pid = wait_for_pid(&sb);
    assert!(alive(pid));
    // Mientras corre, el servidor sigue atendiendo.
    assert_eq!(s.request("ping", json!({}))["result"], json!({}));
    s.send(&json!({"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":id,"reason":"prueba"}}));
    wait_dead(pid);
    // Un ping posterior responde y de la petición cancelada no llega nada.
    let ping = s.next_id;
    s.next_id += 1;
    s.send(&json!({"jsonrpc":"2.0","id":ping,"method":"ping"}));
    loop {
        let m = s.recv();
        assert_ne!(
            m["id"],
            json!(id),
            "respuesta a una petición cancelada: {m}"
        );
        if m["id"] == json!(ping) {
            break;
        }
    }
    // Y la siguiente llamada funciona con normalidad.
    let r = s.call("crewdeck_status", json!({}));
    assert_eq!(r["isError"], false);
    s.finish();
}

#[test]
fn closing_stdin_while_a_call_runs_stops_it_cleanly() {
    let sb = Sandbox::new("eofrun");
    std::fs::create_dir_all(sb.home().join("slow")).unwrap();
    let mut s = sb.spawn("");
    s.initialize();
    s.send(&json!({"jsonrpc":"2.0","id":50,"method":"tools/call",
        "params":{"name":"crewdeck_analyze","arguments":{"path":"slow"}}}));
    let pid = wait_for_pid(&sb);
    let t = Instant::now();
    s.finish();
    assert!(t.elapsed() < Duration::from_secs(10));
    wait_dead(pid);
}

#[test]
fn eof_without_any_message_exits_cleanly() {
    let sb = Sandbox::new("eof");
    let s = sb.spawn("");
    s.finish();
}

/// E2E con el `crewdeck` y el Mole reales de la máquina (solo lectura). Se ejecuta a mano:
/// `cargo test -p crewdeck-cli --test mcp -- --ignored real_install`.
#[test]
#[ignore = "usa el HOME y el Mole reales"]
fn real_install_status_and_software_list() {
    let child = Command::new(env!("CARGO_BIN_EXE_crewdeck"))
        .arg("mcp")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    let mut s = Server::new(child);
    s.initialize();
    for (tool, kind) in [
        ("crewdeck_status", "status"),
        ("crewdeck_software_list", "software"),
    ] {
        let r = s.call(tool, json!({}));
        assert_eq!(r["isError"], false, "{tool}: {r}");
        assert_eq!(r["structuredContent"]["kind"], kind);
        assert_eq!(r["structuredContent"]["schema_version"], 1);
        eprintln!("{tool}: {}", text(&r));
    }
    s.finish();
}
