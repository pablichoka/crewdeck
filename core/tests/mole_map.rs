//! Mapeo de la salida de `mo` al contrato (R5). Las muestras reales de `contracts/samples`
//! (o las de `CREWDECK_SAMPLES`, para que R20 pruebe candidatas) se comprueban con invariantes;
//! los valores exactos van en JSON mínimo dentro de este fichero, que no cambia con las muestras.

use crewdeck_core::backend::mole_map::{action, analyze, software, status};
use crewdeck_core::contract::*;
use crewdeck_core::error::Error;
use std::path::{Path, PathBuf};

fn samples() -> PathBuf {
    std::env::var_os("CREWDECK_SAMPLES")
        .map(PathBuf::from)
        .unwrap_or_else(|| Path::new(env!("CARGO_MANIFEST_DIR")).join("../contracts/samples"))
}

fn read(p: &Path) -> Vec<u8> {
    std::fs::read(p).unwrap_or_else(|e| panic!("falta la muestra {}: {e}", p.display()))
}

/// `linux/<distro>` de cada distro con muestras.
fn linux_dirs() -> Vec<PathBuf> {
    let mut v: Vec<PathBuf> = std::fs::read_dir(samples().join("linux"))
        .expect("no hay muestras de Linux")
        .map(|e| e.unwrap().path())
        .filter(|p| p.is_dir())
        .collect();
    v.sort();
    assert!(!v.is_empty(), "no hay muestras de Linux");
    v
}

/// macOS guarda `<nombre>.notty.stdout`; Linux, `<distro>/<nombre>/notty.stdout`.
fn mac(name: &str) -> Vec<u8> {
    read(&samples().join("macos").join(format!("{name}.notty.stdout")))
}

fn linux(distro: &Path, name: &str) -> Vec<u8> {
    read(&distro.join(name).join("notty.stdout"))
}

fn no_heads(_: &Path) -> Option<Vec<u8>> {
    None
}

fn backend_failed<T: std::fmt::Debug>(r: Result<T, Error>) -> String {
    match r {
        Err(Error::BackendFailed(m)) => m,
        other => panic!("se esperaba backend_failed, salió {other:?}"),
    }
}

// ---------------------------------------------------------------------------------------------
// status

fn check_status(s: &Status, mac: bool) {
    assert!(!s.host.is_empty());
    assert!(s.memory.used_bytes <= s.memory.total_bytes);
    for d in &s.disks {
        assert!(d.free_bytes <= d.total_bytes, "{}", d.mount);
    }
    for v in [
        &s.hardware.model,
        &s.hardware.cpu_model,
        &s.hardware.total_ram,
        &s.hardware.disk_size,
        &s.hardware.os_version,
        &s.hardware.refresh_rate,
        &s.platform,
        &s.memory.pressure,
    ] {
        assert_ne!(v.as_deref(), Some(""), "un `\"\"` de Mole debe salir null");
    }
    assert_eq!(s.cpu.freq_avg_mhz.is_some(), s.cpu.freq_max_mhz.is_some());
    if mac {
        assert!(s.peripherals.is_none() && s.top_apps.is_none() && s.restart_reason.is_none());
        assert!(s.bluetooth.is_some());
        assert!(s.cpu.freq_avg_mhz.is_none());
    } else {
        assert!(s.peripherals.is_some() && s.top_apps.is_some());
        assert!(s.bluetooth.is_none() && s.hardware.refresh_rate.is_none());
    }
    // El envoltorio lo serializa tal cual: tiene que sobrevivir a la ida y vuelta.
    let json = serde_json::to_string(s).unwrap();
    assert_eq!(&serde_json::from_str::<Status>(&json).unwrap(), s);
}

#[test]
fn status_maps_the_macos_sample() {
    check_status(&status::map(&mac("status-json")).unwrap(), true);
}

#[test]
fn status_maps_every_linux_sample() {
    for d in linux_dirs() {
        check_status(&status::map(&linux(&d, "status-json")).unwrap(), false);
    }
}

#[test]
fn status_empty_strings_and_zeros_become_null() {
    let json = br#"{
      "host":"h","platform":"","collected_at":"2026-01-01T00:00:00Z","uptime_seconds":5,"procs":3,
      "hardware":{"model":"","cpu_model":"M4","total_ram":"","disk_size":"1 TB","os_version":"","refresh_rate":"120Hz"},
      "health_score":90,"health_score_msg":"",
      "cpu":{"usage":0,"logical_cpu":8,"core_count":8,"load1":0,"freq_avg_mhz":0,"freq_max_mhz":3200},
      "gpu":[{"name":"G","usage":0,"core_count":0,"note":""},{"name":"H","usage":12.5,"core_count":10,"note":"n"}],
      "memory":{"total":100,"used":40,"available":60,"swap_total":0,"swap_used":0,"pressure":""},
      "disks":[{"mount":"/","device":"","total":1000,"used":1200,"fstype":"","external":false}],
      "thermal":{"cpu_temp":0},
      "batteries":[{"percent":55,"status":"","time_left":"1:00","health":"Good","cycle_count":10,"capacity":90}],
      "peripherals":[{"name":"kb","percent":-1,"level":"Low","status":""},{"name":"m","percent":0,"level":"","status":"ok"}],
      "top_apps":[{"name":"a","id":"","kind":"process","pid":4,"processes":2,"cpu":1,"memory_bytes":9}],
      "restart_reason":"",
      "bluetooth":[{"name":"b","connected":true,"battery":""}]
    }"#;
    let s = status::map(json).unwrap();
    assert_eq!(s.platform, None);
    assert_eq!(s.hardware.model, None);
    assert_eq!(s.hardware.cpu_model.as_deref(), Some("M4"));
    assert_eq!(s.hardware.total_ram, None);
    assert_eq!(s.hardware.refresh_rate.as_deref(), Some("120Hz"));
    assert_eq!(s.health_score_msg, None);
    assert_eq!(
        (s.cpu.freq_avg_mhz, s.cpu.freq_max_mhz),
        (None, Some(3200.0))
    );
    // Un 0 de carga es una medida, no «no medido».
    assert_eq!(s.cpu.load1, Some(0.0));
    assert_eq!(s.gpu[0].core_count, None);
    assert_eq!(s.gpu[0].note, None);
    assert_eq!(s.gpu[0].usage_percent, Some(0.0));
    assert_eq!(s.gpu[1].core_count, Some(10));
    assert_eq!(s.memory.pressure, None);
    assert_eq!(s.memory.swap_total_bytes, Some(0));
    // `used > total` no puede dar un `free` negativo.
    assert_eq!(s.disks[0].free_bytes, 0);
    assert_eq!(s.disks[0].device, None);
    assert_eq!(s.temperature_c, None);
    assert_eq!(s.batteries.unwrap()[0].status, None);
    let p = s.peripherals.unwrap();
    assert_eq!((p[0].percent, p[0].level.as_deref()), (None, Some("Low")));
    assert_eq!(p[1].percent, Some(0.0));
    assert_eq!(s.top_apps.unwrap()[0].id, None);
    assert_eq!(s.restart_reason, None);
    assert_eq!(s.bluetooth.unwrap()[0].battery, None);
}

#[test]
fn status_without_optional_blocks_is_valid() {
    let json = br#"{"host":"h","uptime_seconds":1,"cpu":{"usage":1.5,"logical_cpu":2},
      "memory":{"total":10,"used":5}}"#;
    let s = status::map(json).unwrap();
    assert!(s.gpu.is_empty() && s.disks.is_empty() && s.top_processes.is_empty());
    assert_eq!(s.hardware.os_version, None);
    assert_eq!((s.batteries, s.temperature_c), (None, None));
}

#[test]
fn status_rejects_empty_garbage_and_missing_required_keys() {
    assert!(backend_failed(status::map(b"")).contains("mo status --json"));
    backend_failed(status::map(b"not json"));
    backend_failed(status::map(b"{}"));
    // Falta `memory`: Mole no la dio, no se inventa.
    backend_failed(status::map(
        br#"{"host":"h","uptime_seconds":1,"cpu":{"usage":1,"logical_cpu":1}}"#,
    ));
}

// ---------------------------------------------------------------------------------------------
// analyze

fn check_analyze(a: &Analyze) {
    assert!(!a.path.is_empty());
    for e in &a.entries {
        assert!(!e.kind.category.is_empty(), "{}", e.path);
    }
    if a.overview {
        assert!(a.total_files.is_none() && a.large_files.is_none());
    }
    let json = serde_json::to_string(a).unwrap();
    assert_eq!(&serde_json::from_str::<Analyze>(&json).unwrap(), a);
}

#[test]
fn analyze_maps_the_macos_samples() {
    for name in ["analyze-json", "analyze-json-downloads"] {
        check_analyze(&analyze::map(&mac(name), &no_heads).unwrap());
    }
    let overview = analyze::map(&mac("analyze-json"), &no_heads).unwrap();
    assert!(overview.overview);
}

#[test]
fn analyze_maps_every_linux_sample() {
    for d in linux_dirs() {
        for name in ["analyze-json", "analyze-json-home"] {
            check_analyze(&analyze::map(&linux(&d, name), &no_heads).unwrap());
        }
    }
}

const ANALYZE: &str = r#"{"scan_status":"partial","path":"/h","overview":false,"total_size":900,"total_files":7,
  "entries":[
    {"scan_status":"complete","name":"Foo.app","path":"/h/Foo.app","size":500,"is_dir":true,"cleanable":true,"last_access":""},
    {"scan_status":"unavailable","name":"blob","path":"/h/blob","size":400,"is_dir":false,"insight":false,"mounted":true,"last_access":"2026-01-01T00:00:00Z"}],
  "large_files":[{"name":"report.csv","path":"/h/report.csv","size":400}]}"#;

#[test]
fn analyze_maps_fields_and_classifies_with_name_and_head() {
    let elf = b"\x7fELF\x02\x01\x01\x00".to_vec();
    let head = move |p: &Path| (p == Path::new("/h/blob")).then(|| elf.clone());
    let a = analyze::map(ANALYZE.as_bytes(), &head).unwrap();
    assert_eq!(
        (a.scan_status, a.total_bytes, a.total_files),
        (ScanStatus::Partial, 900, Some(7))
    );
    let (app, blob) = (&a.entries[0], &a.entries[1]);
    assert_eq!(app.kind.category, "app");
    assert_eq!(
        (app.cleanable, app.insight, app.last_access.clone()),
        (Some(true), None, None)
    );
    assert_eq!(blob.scan_status, ScanStatus::Unavailable);
    // Sin extensión conocida decide la firma de los primeros bytes.
    assert_eq!(blob.kind.category, "executable");
    assert_eq!((blob.mounted, blob.insight), (Some(true), Some(false)));
    let big = &a.large_files.unwrap()[0];
    assert_eq!(
        (big.size_bytes, big.kind.extension.as_deref()),
        (400, Some("csv"))
    );
    // Sin cabecera legible, el nombre sin extensión es `other`.
    let a = analyze::map(ANALYZE.as_bytes(), &no_heads).unwrap();
    assert_eq!(a.entries[1].kind.category, "other");
}

#[test]
fn analyze_null_lists_are_empty_or_null_and_garbage_fails() {
    let json =
        br#"{"scan_status":"complete","path":"/","overview":true,"total_size":1,"entries":null}"#;
    let a = analyze::map(json, &no_heads).unwrap();
    assert!(a.entries.is_empty() && a.large_files.is_none() && a.total_files.is_none());
    backend_failed(analyze::map(b"", &no_heads));
    backend_failed(analyze::map(br#"{"path":"/"}"#, &no_heads));
    // Un `scan_status` que no es del contrato no se adivina.
    backend_failed(analyze::map(
        br#"{"scan_status":"weird","path":"/","overview":false,"total_size":1}"#,
        &no_heads,
    ));
}

#[test]
fn read_head_reads_files_and_skips_everything_else() {
    let dir = std::env::temp_dir().join(format!("crewdeck-r5-heads-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join("f");
    std::fs::write(&file, vec![7u8; 2000]).unwrap();
    assert_eq!(analyze::read_head(&file).unwrap().len(), 512);
    assert_eq!(analyze::read_head(&dir), None);
    assert_eq!(analyze::read_head(&dir.join("missing")), None);
    let link = dir.join("l");
    std::os::unix::fs::symlink(&file, &link).unwrap();
    assert_eq!(analyze::read_head(&link), None);
    std::fs::remove_dir_all(&dir).unwrap();
}

// ---------------------------------------------------------------------------------------------
// software

#[test]
fn parse_size_follows_the_decimal_text_of_macos() {
    let ok = [
        ("3.39GB", 3_390_000_000),
        ("27.0MB", 27_000_000),
        ("172KB", 172_000),
        ("4KB", 4_000),
        ("0B", 0),
        ("1.5TB", 1_500_000_000_000),
        (" 12.0MB ", 12_000_000),
    ];
    for (text, bytes) in ok {
        assert_eq!(software::parse_size(text), Some(bytes), "{text}");
    }
    for text in [
        "--",
        "N/A",
        "N/A (Steam-managed)",
        "",
        "GB",
        "3.39",
        "3.39XB",
        "-1MB",
    ] {
        assert_eq!(software::parse_size(text), None, "{text}");
    }
}

#[test]
fn software_maps_the_macos_samples() {
    for name in ["uninstall-list", "uninstall-list-warm"] {
        let r = software::map_list(&mac(name)).unwrap();
        assert_eq!(r.mode(), Mode::Preview);
        assert!(!r.items().is_empty());
        for i in r.items() {
            assert!(i.id.starts_with("app:") && i.id.len() > 4);
            // macOS no da ni `last_used` ni nada para deducir privilegios.
            assert_eq!(
                (i.last_used, i.needs_privileges, i.detail.as_deref()),
                (None, None, None)
            );
            assert_eq!(i.status, ItemStatus::Pending);
        }
        assert!(!r.needs_privileges());
        let known: Vec<u64> = r.items().iter().filter_map(|i| i.size_bytes).collect();
        assert_eq!(
            r.total_bytes(),
            (!known.is_empty()).then(|| known.iter().sum())
        );
    }
    // La lista en frío tiene todo `--`; la caliente trae tamaños: los dos son válidos.
    let cold = software::map_list(&mac("uninstall-list")).unwrap();
    assert!(cold.items().iter().any(|i| i.size_bytes.is_none()));
}

#[test]
fn software_maps_every_linux_sample() {
    for d in linux_dirs() {
        let r = software::map_list(&linux(&d, "uninstall-list")).unwrap();
        assert!(!r.items().is_empty());
        for i in r.items() {
            // `size_kb` manda sobre el texto de `size`.
            assert!(i.size_bytes.is_some_and(|b| b % 1024 == 0), "{}", i.id);
            assert_eq!(i.last_used, None);
        }
        let flatpak = r.items().iter().find(|i| i.source == "Flatpak").unwrap();
        assert_eq!(flatpak.needs_privileges, None);
        let sys = r.items().iter().find(|i| i.id == "app:xterm").unwrap();
        assert_eq!(sys.needs_privileges, Some(true));
        assert!(r.needs_privileges());
    }
}

#[test]
fn software_linux_empty_list_is_text_and_valid() {
    let empty = linux_dirs()[0].join("x-uninstall-list-empty/notty.stdout");
    if empty.exists() {
        let r = software::map_list(&read(&empty)).unwrap();
        assert!(r.items().is_empty() && !r.needs_privileges() && r.total_bytes().is_none());
    }
    let r = software::map_list(b"No removable apps found.\n").unwrap();
    assert!(r.items().is_empty());
    assert!(software::map_list(b"[]").unwrap().items().is_empty());
    backend_failed(software::map_list(b"No apps today\n"));
    backend_failed(software::map_list(b""));
}

#[test]
fn software_linux_kinds_decide_privileges() {
    let kinds = [
        ("pacman", Some(true)),
        ("aur", Some(true)),
        ("apt", Some(true)),
        ("snap", Some(true)),
        ("webapp", Some(false)),
        ("appimage", Some(false)),
        ("flatpak", None),
        ("tui", None),
        ("orphan", None),
        ("something-new", None),
    ];
    for (kind, want) in kinds {
        let json = format!(
            r#"[{{"name":"N","uninstall_name":"n","source":"s","kind":"{kind}","size":"1.0MB","size_kb":10,"last_used_epoch":1700000000}}]"#
        );
        let r = software::map_list(json.as_bytes()).unwrap();
        let i = &r.items()[0];
        assert_eq!(i.needs_privileges, want, "{kind}");
        assert_eq!(
            (i.size_bytes, i.last_used),
            (Some(10 * 1024), Some(1_700_000_000))
        );
    }
    // Sin `size_kb` se cae al texto; `last_used_epoch` 0 es «nunca».
    let r = software::map_list(
        br#"[{"name":"N","uninstall_name":"n","source":"s","kind":"apt","size":"2.5MB","last_used_epoch":0}]"#,
    )
    .unwrap();
    assert_eq!(
        (r.items()[0].size_bytes, r.items()[0].last_used),
        (Some(2_500_000), None)
    );
}

fn listed() -> SoftwareReport {
    software::map_list(
        br#"[
        {"name":"GrafX2","uninstall_name":"com.chez.GrafX2","source":"Flatpak","kind":"flatpak","size_kb":100},
        {"name":"XTerm","uninstall_name":"xterm","source":"apt","kind":"apt","size_kb":200},
        {"name":"Tool, Big","uninstall_name":"tool","source":"apt","kind":"apt","size_kb":300}]"#,
    )
    .unwrap()
}

fn ids(v: &[&str]) -> Vec<String> {
    v.iter().map(|s| format!("app:{s}")).collect()
}

#[test]
fn software_apply_reads_the_text_not_the_exit_code() {
    // Mezcla: el Flatpak de usuario se quitó, apt pidió root. Mole sale 0 con esto.
    let out = b"\n\xe2\x9e\xa4 GrafX2 Flatpak\n\xe2\x97\x8e Needs admin access, not removed: xterm\n\nUninstall complete\nRemoved: GrafX2\nNot removed: 1 app\n";
    let r = software::map_apply(&listed(), &ids(&["com.chez.GrafX2", "xterm"]), out).unwrap();
    assert_eq!(r.mode(), Mode::Applied);
    let by = |id: &str| r.items().iter().find(|i| i.id == id).unwrap();
    assert_eq!(by("app:com.chez.GrafX2").status, ItemStatus::Done);
    assert_eq!(by("app:com.chez.GrafX2").detail, None);
    let x = by("app:xterm");
    assert_eq!(
        (x.status, x.detail.as_deref(), x.needs_privileges),
        (ItemStatus::Skipped, Some("needs_privileges"), Some(true))
    );
    assert!(r.needs_privileges());
    // Solo cuenta lo quitado.
    assert_eq!(r.total_bytes(), Some(100 * 1024));
    assert_eq!(r.exit_code(), 0);
}

#[test]
fn software_apply_exit_3_only_when_everything_needs_root() {
    let out = b"\xe2\x97\x8e Needs admin access, not removed: xterm tool\nNothing was removed\nNot removed: 2 apps\n";
    let r = software::map_apply(&listed(), &ids(&["xterm", "tool"]), out).unwrap();
    assert!(r.items().iter().all(|i| i.status == ItemStatus::Skipped));
    assert_eq!((r.exit_code(), r.total_bytes()), (3, None));
}

#[test]
fn software_apply_names_with_commas_and_failed_items() {
    let out = b"Uninstall complete\nRemoved: XTerm, Tool, Big\n";
    let r =
        software::map_apply(&listed(), &ids(&["xterm", "tool", "com.chez.GrafX2"]), out).unwrap();
    let st: Vec<_> = r.items().iter().map(|i| i.status).collect();
    assert_eq!(st, [ItemStatus::Done, ItemStatus::Done, ItemStatus::Failed]);
    assert_eq!(r.total_bytes(), Some((200 + 300) * 1024));
}

#[test]
fn software_apply_rejects_output_that_is_not_the_mole_summary() {
    backend_failed(software::map_apply(&listed(), &ids(&["xterm"]), b""));
    backend_failed(software::map_apply(
        &listed(),
        &ids(&["xterm"]),
        b"Run mo uninstall in a terminal\n",
    ));
}

// ---------------------------------------------------------------------------------------------
// clean | optimize

fn action_samples() -> Vec<(String, &'static str, Mode, Vec<u8>)> {
    let mut v = Vec::new();
    for cmd in ["clean", "optimize"] {
        let p = samples()
            .join("macos")
            .join(format!("{cmd}-json"))
            .join("notty.stdout");
        v.push((format!("macos/{cmd}"), cmd, Mode::Preview, read(&p)));
        for d in linux_dirs() {
            for (file, mode) in [("notty", Mode::Preview), ("real", Mode::Applied)] {
                let p = d.join(format!("{cmd}-json")).join(format!("{file}.stdout"));
                v.push((format!("{}/{cmd}/{file}", d.display()), cmd, mode, read(&p)));
            }
        }
    }
    v
}

#[test]
fn action_maps_every_emitter_sample() {
    for (name, cmd, mode, bytes) in action_samples() {
        let r = action::map(&bytes, cmd, mode).unwrap_or_else(|e| panic!("{name}: {e}"));
        assert_eq!(r.mode(), mode, "{name}");
        assert!(!r.items().is_empty(), "{name}");
        assert_eq!(
            r.needs_privileges(),
            r.items().iter().any(|i| i.needs_privileges),
            "{name}"
        );
        for i in r.items() {
            assert!(!i.id.is_empty() && !i.label.is_empty(), "{name}");
            if mode == Mode::Preview {
                // `optimize` marca `skipped` lo que no hace falta; solo `clean` es todo pendiente.
                assert!(
                    i.status != ItemStatus::Done && i.status != ItemStatus::Failed,
                    "{name}"
                );
            }
        }
        // Lo que el emisor da como total es lo que sale, no una suma propia.
        let emitter: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(r.total_bytes(), emitter["total_bytes"].as_u64(), "{name}");
        // Sin sudo no se puede quedar nada pendiente de root: salir 3 solo si nada se hizo.
        let code = r.exit_code();
        assert!(code == 0 || code == 3, "{name}");
        if mode == Mode::Preview {
            assert_eq!(code, 0, "{name}");
        }
    }
}

#[test]
fn linux_clean_privileged_steps_are_flagged_and_skipped_without_sudo() {
    for d in linux_dirs() {
        let pre = action::map(&linux(&d, "clean-json"), "clean", Mode::Preview).unwrap();
        assert!(pre.needs_privileges());
        let sys: Vec<_> = pre.items().iter().filter(|i| i.needs_privileges).collect();
        assert!(!sys.is_empty());
        assert!(sys.iter().all(|i| i.status == ItemStatus::Pending));
        let real = read(&d.join("clean-json/real.stdout"));
        let real = action::map(&real, "clean", Mode::Applied).unwrap();
        let skipped: Vec<_> = real
            .items()
            .iter()
            .filter(|i| i.status == ItemStatus::Skipped)
            .collect();
        assert!(!skipped.is_empty());
        for i in skipped {
            assert_eq!(i.detail.as_deref(), Some("needs_privileges"));
            assert!(i.needs_privileges);
        }
        // Lo demás se hizo: el paso omitido por root no convierte la salida en 3.
        assert_eq!(real.exit_code(), 0);
    }
}

fn report(extra: &str) -> String {
    format!(
        r#"{{"emitter_version":1,"command":"clean","os":"linux","mode":"applied","complete":true,"total_bytes":5,{extra}}}"#
    )
}

const SKIPPED: &str = r#"{"id":"a","label":"A","bytes":null,"count":null,"needs_privileges":true,"status":"skipped","detail":"needs_privileges","paths":[{"path":"/x"}]}"#;

#[test]
fn action_exit_3_when_nothing_could_be_done_for_lack_of_privileges() {
    let r = action::map(
        report(&format!(r#""items":[{SKIPPED}]"#)).as_bytes(),
        "clean",
        Mode::Applied,
    )
    .unwrap();
    assert_eq!(r.exit_code(), 3);
    assert!(r.needs_privileges());
    let done = SKIPPED.replace(r#""status":"skipped""#, r#""status":"done""#);
    let r = action::map(
        report(&format!(r#""items":[{SKIPPED},{done}]"#)).as_bytes(),
        "clean",
        Mode::Applied,
    )
    .unwrap();
    assert_eq!(r.exit_code(), 0);
}

#[test]
fn action_rejects_a_report_that_is_not_the_one_requested() {
    let items = format!(r#""items":[{SKIPPED}]"#);
    let ok = report(&items);
    action::map(ok.as_bytes(), "clean", Mode::Applied).unwrap();
    // Otro modo, otro comando, otra versión del emisor, ejecución a medias, sin items, vacío.
    backend_failed(action::map(ok.as_bytes(), "clean", Mode::Preview));
    backend_failed(action::map(ok.as_bytes(), "optimize", Mode::Applied));
    backend_failed(action::map(
        ok.replace("\"emitter_version\":1", "\"emitter_version\":2")
            .as_bytes(),
        "clean",
        Mode::Applied,
    ));
    let cut = ok.replace("\"complete\":true", "\"complete\":false");
    assert!(
        backend_failed(action::map(cut.as_bytes(), "clean", Mode::Applied)).contains("a medias")
    );
    backend_failed(action::map(report("").as_bytes(), "clean", Mode::Applied));
    backend_failed(action::map(b"", "clean", Mode::Applied));
    backend_failed(action::map(
        b"Unknown option: --json",
        "clean",
        Mode::Applied,
    ));
}

#[test]
fn real_free_space_replaces_finders_number_and_reports_the_purgeable_part() {
    let mut s = status::map(&mac("status-json")).unwrap();
    let finder = s.disks[0].free_bytes;
    status::apply_real_free(&mut s, &|_| Some(finder - 200_000_000_000));
    assert_eq!(s.disks[0].free_bytes, finder - 200_000_000_000);
    assert_eq!(s.disks[0].purgeable_bytes, Some(200_000_000_000));
    // Ruido entre lecturas, o sin lectura: no hay purgable que contar.
    let real = s.disks[0].free_bytes;
    status::apply_real_free(&mut s, &|_| Some(real - 1_000));
    assert_eq!(s.disks[0].purgeable_bytes, None);
    status::apply_real_free(&mut s, &|_| None);
    assert_eq!(s.disks[0].free_bytes, real - 1_000);
    assert!(status::real_free_bytes("/").is_some_and(|b| b > 0));
}
