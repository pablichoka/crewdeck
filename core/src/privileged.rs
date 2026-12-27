//! Pasos de `clean` y `optimize` que piden administrador (solo macOS).
//!
//! Mole corre siempre sin privilegios (`sudo` bloqueado): lo que necesita administrador lo hace
//! Crewdeck con esta **lista fija** de órdenes, en un único diálogo de autenticación de macOS
//! (`do shell script … with administrator privileges`). Nada de lo que el usuario puede escribir
//! (Mole, configuración, argumentos) llega a ejecutarse como root, y Crewdeck no ve la contraseña.

use crate::backend::mole::run_captured;
use crate::contract::{ActionItem, ActionReport, ItemStatus, Mode};
use crate::error::Error;
use std::process::{Command, Stdio};
use std::time::Duration;

/// `detail` de lo que no se hizo porque el usuario cerró el diálogo.
pub const CANCELLED: &str = "admin_cancelled";

/// Tareas de `optimize` que Crewdeck sabe hacer como root.
const OPTIMIZE: [&str; 4] = [
    "network_optimization",
    "network_stack_optimize",
    "disk_permissions_repair",
    "spotlight_index_optimize",
];
/// La sección «System» de `clean`.
const SYSTEM: &str = "system";

fn label(id: &str) -> &str {
    match id {
        SYSTEM => "System",
        "network_optimization" => "Network Cache Refresh",
        "network_stack_optimize" => "Network Stack Refresh",
        "disk_permissions_repair" => "Permission Repair",
        "spotlight_index_optimize" => "Spotlight Optimization",
        other => other,
    }
}

/// Rechaza, antes de tocar nada, un `--admin` que no sea de la lista del comando.
pub fn validate(command: &str, ids: &[String], apply: bool) -> Result<(), Error> {
    if !ids.is_empty() && (!apply || !cfg!(target_os = "macos")) {
        return Err(Error::Usage(
            "--admin solo vale con --apply y en macOS".to_string(),
        ));
    }
    let known = |id: &str| match command {
        "clean" => id == SYSTEM,
        _ => OPTIMIZE.contains(&id),
    };
    match ids.iter().find(|i| !known(i)) {
        Some(bad) => Err(Error::Usage(format!(
            "{bad}: no es una tarea de administrador de `{command}`"
        ))),
        None => Ok(()),
    }
}

/// Imprime el tamaño de cada fichero que casa.
const MEASURE: &str = "-exec /usr/bin/stat -f %z {} \\;";

/// Borrados de sistema: carpetas fijas de `root`, solo ficheros (sin seguir enlaces) de más de
/// 7 días. Los mismos sitios y antigüedades que la sección «System» de Mole, sin `com.apple.*`.
fn system_finds(root: &str, action: &str) -> String {
    let sweep = |dir: &str, depth: u8, names: &str| {
        format!(
            "[ -d '{root}{dir}' ] && /usr/bin/find -x '{root}{dir}' -maxdepth {depth} -type f {names} \
             ! -path '*/com.apple.*' -mtime +7 {action} 2>/dev/null"
        )
    };
    [
        sweep(
            "/Library/Caches",
            5,
            "\\( -name '*.cache' -o -name '*.tmp' -o -name '*.log' \\)",
        ),
        sweep("/Library/Logs/DiagnosticReports", 1, ""),
        sweep(
            "/private/var/log",
            3,
            "\\( -name '*.log' -o -name '*.gz' -o -name '*.asl' \\)",
        ),
        sweep("/Library/Logs/Adobe", 5, ""),
        sweep("/Library/Logs/CreativeCloud", 5, ""),
    ]
    .join("\n")
}

const SUM: &str = "/usr/bin/awk '{s+=$1} END {printf \"%.0f\", s}'";

fn script(ids: &[String], uid: u32, root: &str) -> String {
    let mut s = String::from(
        "run() { id=\"$1\"; shift; if out=$(\"$@\" 2>&1); then echo \"@$id ok\"; \
         else echo \"@$id fail $(echo \"$out\" | /usr/bin/tail -n 1)\"; fi; }\n",
    );
    for id in ids {
        let step = match id.as_str() {
            // Lo liberado es la diferencia: lo que no se dejó borrar no cuenta.
            SYSTEM => format!(
                "left() {{\n{}\n}}\nbefore=$(left | {SUM})\n{}\nafter=$(left | {SUM})\n\
                 if [ \"$after\" != 0 ] && [ \"$after\" = \"$before\" ]; \
                 then echo '@system fail no se pudo borrar'; \
                 else echo \"@system ok $((before > after ? before - after : 0))\"; fi",
                system_finds(root, MEASURE),
                system_finds(root, "-delete")
            ),
            "network_optimization" => format!(
                "run {id} /bin/sh -c '/usr/bin/dscacheutil -flushcache && /usr/bin/killall -u _mdnsresponder -HUP mDNSResponder'"
            ),
            "network_stack_optimize" => format!(
                "run {id} /bin/sh -c '/sbin/route -n flush && /usr/sbin/arp -a -d'"
            ),
            "disk_permissions_repair" => {
                format!("run {id} /usr/sbin/diskutil resetUserPermissions / {uid}")
            }
            "spotlight_index_optimize" => format!("run {id} /usr/bin/mdutil -E /"),
            _ => continue,
        };
        s.push_str(&step);
        s.push('\n');
    }
    s
}

/// Lo que el usuario puede ver sin ser administrador: una cota inferior de lo que se borraría.
fn system_bytes(root: &str) -> Option<u64> {
    let script = format!("{{\n{}\n}} | {SUM}", system_finds(root, MEASURE));
    let out = Command::new("/bin/sh")
        .args(["-c", &script])
        .stdin(Stdio::null())
        .output()
        .ok()?;
    String::from_utf8_lossy(&out.stdout)
        .trim()
        .parse()
        .ok()
        .filter(|b| *b > 0)
}

const DIALOG: &str = r#"on run argv
    with timeout of 900 seconds
        do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges without altering line endings
    end timeout
end run"#;

/// Tope del diálogo y de las órdenes. La app le suma este margen a su vigilante (`Command.swift`).
const DIALOG_LIMIT: Duration = Duration::from_secs(930);

/// `Ok(None)`: el usuario canceló.
///
/// Con `run_captured`, si llega SIGTERM o SIGINT (la app corta) o se agota el tope, `osascript` muere
/// con `crewdeck`: un diálogo sin contestar ya no puede ejecutar nada después.
fn as_admin(script: &str, prompt: &str) -> Result<Option<String>, String> {
    let mut cmd = Command::new("/usr/bin/osascript");
    cmd.args(["-e", DIALOG, script, prompt]);
    // El error de `run_captured` repite el guion entero: no sirve como `detail`.
    let out = run_captured(cmd, DIALOG_LIMIT)
        .map_err(|_| "el diálogo de administrador no respondió".to_string())?;
    if out.status.success() {
        return Ok(Some(String::from_utf8_lossy(&out.stdout).into_owned()));
    }
    let err = String::from_utf8_lossy(&out.stderr);
    if err.contains("(-128)") {
        Ok(None)
    } else {
        Err(err.trim().to_string())
    }
}

/// En la vista previa, lo que Crewdeck puede hacer como administrador queda `pending` y marcado.
pub fn preview(command: &str, report: ActionReport) -> ActionReport {
    if !cfg!(target_os = "macos") {
        return report;
    }
    mark(command, report, &|| system_bytes(""))
}

fn mark(command: &str, report: ActionReport, size: &dyn Fn() -> Option<u64>) -> ActionReport {
    let mut items = report.items().to_vec();
    let mut total = report.total_bytes();
    for i in &mut items {
        if command == "clean" && i.id == SYSTEM && i.needs_privileges {
            i.bytes = size();
            total = i.bytes.map_or(total, |b| Some(total.unwrap_or(0) + b));
        } else if command == "optimize"
            && OPTIMIZE.contains(&i.id.as_str())
            && i.detail.as_deref() == Some("applied")
        {
            i.needs_privileges = true;
        } else {
            continue;
        }
        i.status = ItemStatus::Pending;
        i.detail = None;
    }
    ActionReport::new(report.mode(), items, total)
}

/// Tras el `--apply` sin privilegios de Mole, pide permiso y hace las tareas de `ids`.
pub fn apply(report: ActionReport, ids: &[String]) -> ActionReport {
    if ids.is_empty() {
        return report;
    }
    let names: Vec<&str> = ids.iter().map(|i| label(i)).collect();
    let prompt = format!(
        "Crewdeck necesita permisos de administrador para: {}.",
        names.join(", ")
    );
    // SAFETY: getuid no tiene precondiciones ni puede fallar.
    let uid = unsafe { libc::getuid() };
    merge(report, ids, as_admin(&script(ids, uid, ""), &prompt))
}

fn merge(
    report: ActionReport,
    ids: &[String],
    outcome: Result<Option<String>, String>,
) -> ActionReport {
    let mut items = report.items().to_vec();
    let mut total = report.total_bytes();
    for id in ids {
        let at = items.iter().position(|i| &i.id == id).unwrap_or_else(|| {
            items.push(ActionItem {
                id: id.clone(),
                label: label(id).to_string(),
                bytes: None,
                count: None,
                needs_privileges: false,
                status: ItemStatus::Pending,
                detail: None,
            });
            items.len() - 1
        });
        let item = &mut items[at];
        item.needs_privileges = false;
        item.bytes = None;
        let (status, detail) = match &outcome {
            Ok(None) => (ItemStatus::Skipped, Some(CANCELLED.to_string())),
            Err(e) => (ItemStatus::Failed, Some(e.clone())),
            Ok(Some(out)) => {
                let line = out.lines().find_map(|l| l.strip_prefix(&format!("@{id} ")));
                match line.map(|l| l.split_once(' ').unwrap_or((l, ""))) {
                    Some(("ok", bytes)) => {
                        item.bytes = bytes.trim().parse().ok();
                        total = item.bytes.map_or(total, |b| Some(total.unwrap_or(0) + b));
                        (ItemStatus::Done, None)
                    }
                    Some((_, why)) => (ItemStatus::Failed, Some(why.trim().to_string())),
                    None => (ItemStatus::Failed, Some("sin resultado".to_string())),
                }
            }
        };
        item.status = status;
        item.detail = detail;
    }
    ActionReport::new(Mode::Applied, items, total)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(id: &str, needs: bool, detail: &str) -> ActionItem {
        ActionItem {
            id: id.to_string(),
            label: id.to_string(),
            bytes: None,
            count: None,
            needs_privileges: needs,
            status: ItemStatus::Skipped,
            detail: Some(detail.to_string()),
        }
    }

    fn ids(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn only_listed_tasks_are_accepted() {
        assert!(validate("clean", &ids(&["system; rm -rf /"]), true).is_err());
        assert!(validate("optimize", &ids(&["system"]), true).is_err());
        // `periodic` ejecuta guiones de `/usr/local/etc/periodic`: no se corre como root.
        assert!(validate("optimize", &ids(&["periodic_maintenance"]), true).is_err());
        assert!(validate("clean", &ids(&["system"]), false).is_err());
        assert!(validate("clean", &[], false).is_ok());
    }

    #[test]
    fn the_preview_offers_what_can_be_elevated() {
        let r = ActionReport::new(
            Mode::Preview,
            vec![item("system", true, "needs_privileges")],
            Some(10),
        );
        let r = mark("clean", r, &|| Some(5));
        assert_eq!(r.items()[0].status, ItemStatus::Pending);
        assert_eq!((r.items()[0].bytes, r.total_bytes()), (Some(5), Some(15)));
        let r = ActionReport::new(
            Mode::Preview,
            vec![
                item("network_stack_optimize", false, "applied"),
                item("disk_permissions_repair", false, "unchanged"),
            ],
            None,
        );
        let r = mark("optimize", r, &|| None);
        assert!(r.items()[0].needs_privileges && !r.items()[1].needs_privileges);
    }

    #[test]
    fn cancelling_does_nothing_and_says_so_and_results_are_per_task() {
        let base = || ActionReport::new(Mode::Applied, vec![item("system", true, "x")], Some(1));
        let r = merge(base(), &ids(&["system"]), Ok(None));
        assert_eq!(r.items()[0].status, ItemStatus::Skipped);
        assert_eq!(r.items()[0].detail.as_deref(), Some(CANCELLED));
        let r = merge(
            base(),
            &ids(&["system"]),
            Ok(Some("@system ok 41\n".to_string())),
        );
        assert_eq!(
            (r.items()[0].status, r.total_bytes()),
            (ItemStatus::Done, Some(42))
        );
        let r = merge(
            base(),
            &ids(&["spotlight_index_optimize"]),
            Ok(Some("@spotlight_index_optimize fail no\n".to_string())),
        );
        assert_eq!(r.items()[1].status, ItemStatus::Failed);
    }

    /// El guion real, sin privilegios, sobre un árbol falso: solo lo viejo y sin seguir enlaces.
    #[cfg(target_os = "macos")]
    #[test]
    fn the_system_script_deletes_only_old_files_in_the_listed_places() {
        let root = std::env::temp_dir().join(format!("crewdeck-priv-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let caches = root.join("Library/Caches");
        let outside = root.join("outside");
        for d in [&caches, &outside, &caches.join("com.apple.x")] {
            std::fs::create_dir_all(d).unwrap();
        }
        let old = |p: &std::path::Path| {
            std::fs::write(p, b"1234").unwrap();
            let ok = Command::new("/usr/bin/touch")
                .args(["-t", "200001010000"])
                .arg(p)
                .status()
                .unwrap();
            assert!(ok.success());
        };
        let (gone, kept_apple, kept_out) = (
            caches.join("a.cache"),
            caches.join("com.apple.x/b.cache"),
            outside.join("c.cache"),
        );
        for p in [&gone, &kept_apple, &kept_out] {
            old(p);
        }
        std::fs::write(caches.join("new.cache"), b"1").unwrap();
        std::os::unix::fs::symlink(&outside, caches.join("link")).unwrap();
        let root_str = root.to_str().unwrap();
        assert_eq!(system_bytes(root_str), Some(4));
        let out = Command::new("/bin/sh")
            .args(["-c", &script(&ids(&["system"]), 501, root_str)])
            .output()
            .unwrap();
        assert_eq!(String::from_utf8_lossy(&out.stdout).trim(), "@system ok 4");
        assert!(!gone.exists() && kept_apple.exists() && kept_out.exists());
        assert!(caches.join("new.cache").exists());

        // Lo que no se deja borrar no cuenta como liberado.
        let locked = caches.join("ro");
        std::fs::create_dir_all(&locked).unwrap();
        old(&locked.join("d.cache"));
        let mode = |m| {
            std::fs::set_permissions(&locked, std::os::unix::fs::PermissionsExt::from_mode(m))
                .unwrap()
        };
        mode(0o555);
        let out = Command::new("/bin/sh")
            .args(["-c", &script(&ids(&["system"]), 501, root_str)])
            .output()
            .unwrap();
        mode(0o755);
        assert_eq!(
            String::from_utf8_lossy(&out.stdout).trim(),
            "@system fail no se pudo borrar"
        );
        let _ = std::fs::remove_dir_all(&root);
    }
}
