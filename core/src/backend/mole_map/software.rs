//! `mo uninstall --list` → `SoftwareReport` (contracts/v1.md §5.4) y el texto de
//! `mo uninstall --yes <nombre>…` (solo Linux) → estado por id.
//!
//! La forma del JSON decide el SO: Linux trae `size_kb`, `kind` y `last_used_epoch`; macOS solo
//! `size` en texto.

use crate::contract::*;
use crate::error::Error;
use serde::Deserialize;

/// Lo que Mole imprime en Linux cuando no hay ninguna app con `.desktop` (servidor): texto, no `[]`.
const EMPTY_LIST_TEXT: &str = "No removable apps found.";
const NEEDS_ADMIN: &str = "Needs admin access, not removed:";
const REMOVED: &str = "Removed:";
/// Cierres del resumen de `mo uninstall`; sirven para reconocer que la salida es la de Mole.
const SUMMARY_MARKERS: [&str; 2] = ["Nothing was removed", "Uninstall complete"];

#[derive(Deserialize)]
struct RawItem {
    name: String,
    uninstall_name: String,
    source: String,
    kind: Option<String>,
    size: Option<String>,
    size_kb: Option<u64>,
    last_used_epoch: Option<i64>,
}

/// Tamaño en texto decimal de macOS: `3.39GB`, `172KB`. `--`, `N/A` y lo que no encaja → `None`.
pub fn parse_size(s: &str) -> Option<u64> {
    let s = s.trim();
    let split = s.find(|c: char| c.is_ascii_alphabetic())?;
    let (num, unit) = s.split_at(split);
    let mult: f64 = match unit {
        "B" => 1.0,
        "KB" => 1e3,
        "MB" => 1e6,
        "GB" => 1e9,
        "TB" => 1e12,
        _ => return None,
    };
    let n: f64 = num.trim().parse().ok()?;
    (n.is_finite() && n >= 0.0).then(|| (n * mult).round() as u64)
}

/// Linux: pacman, aur, apt y snap piden root; webapp y appimage no; flatpak (el JSON no trae el
/// `scope`), tui y orphan no se pueden deducir.
fn needs_privileges(kind: Option<&str>) -> Option<bool> {
    match kind? {
        "pacman" | "aur" | "apt" | "snap" => Some(true),
        "webapp" | "appimage" => Some(false),
        _ => None,
    }
}

fn map_item(r: RawItem) -> SoftwareItem {
    SoftwareItem {
        id: format!("app:{}", r.uninstall_name),
        name: r.name,
        source: r.source,
        size_bytes: r
            .size_kb
            .map(|kb| kb * 1024)
            .or_else(|| r.size.as_deref().and_then(parse_size)),
        last_used: r.last_used_epoch.filter(|t| *t != 0),
        needs_privileges: needs_privileges(r.kind.as_deref()),
        status: ItemStatus::Pending,
        detail: None,
    }
}

fn total(items: &[SoftwareItem]) -> Option<u64> {
    items
        .iter()
        .filter_map(|i| i.size_bytes)
        .reduce(|a, b| a + b)
}

pub fn map_list(stdout: &[u8]) -> Result<SoftwareReport, Error> {
    let items: Vec<SoftwareItem> = if String::from_utf8_lossy(stdout).trim() == EMPTY_LIST_TEXT {
        Vec::new()
    } else {
        let raw: Vec<RawItem> = serde_json::from_slice(stdout).map_err(|e| {
            Error::BackendFailed(format!(
                "la salida de `mo uninstall --list` no es JSON ni «{EMPTY_LIST_TEXT}»: {e}"
            ))
        })?;
        raw.into_iter().map(map_item).collect()
    };
    let total_bytes = total(&items);
    Ok(SoftwareReport::new(Mode::Preview, items, total_bytes))
}

/// Resultado de `mo uninstall --yes <nombres>` (Linux). Mole sale 1 si no quitó nada y 0 si quitó
/// algo aunque falte root: el estado de cada id sale del texto, no del código.
/// `listed` = la lista de `--list`; `wanted` = ids `app:<uninstall_name>` pedidos, ya comprobados
/// contra ella.
pub fn map_apply(
    listed: &SoftwareReport,
    wanted: &[String],
    stdout: &[u8],
) -> Result<SoftwareReport, Error> {
    let text = String::from_utf8_lossy(stdout);
    let mut no_admin: Vec<&str> = Vec::new();
    let mut removed = String::new();
    let mut recognised = false;
    for line in text.lines().map(str::trim) {
        // Las líneas llevan un icono delante (`◎ Needs admin access…`).
        if let Some(i) = line.find(NEEDS_ADMIN) {
            no_admin.extend(line[i + NEEDS_ADMIN.len()..].split_whitespace());
            recognised = true;
        } else if let Some(rest) = line.strip_prefix(REMOVED) {
            removed = rest.trim().to_string();
            recognised = true;
        } else if SUMMARY_MARKERS.iter().any(|m| line.contains(m)) {
            recognised = true;
        }
    }
    if !recognised {
        return Err(Error::BackendFailed(
            "la salida de `mo uninstall --yes` no trae el resumen de Mole".to_string(),
        ));
    }
    // Mole lista los quitados por nombre, separados por «, ».
    let removed = format!(", {removed}, ");
    let items: Vec<SoftwareItem> = wanted
        .iter()
        .filter_map(|id| listed.items().iter().find(|i| &i.id == id))
        .map(|i| {
            let mut i = i.clone();
            let uninstall_name = i.id.strip_prefix("app:").unwrap_or(&i.id);
            if no_admin.contains(&uninstall_name) {
                i.status = ItemStatus::Skipped;
                i.detail = Some(DETAIL_NEEDS_PRIVILEGES.to_string());
                i.needs_privileges = Some(true);
            } else if removed.contains(&format!(", {}, ", i.name)) {
                i.status = ItemStatus::Done;
            } else {
                i.status = ItemStatus::Failed;
            }
            i
        })
        .collect();
    // Tras `--apply` el total es lo que se quitó, no lo pedido.
    let freed: Vec<SoftwareItem> = items
        .iter()
        .filter(|i| i.status == ItemStatus::Done)
        .cloned()
        .collect();
    Ok(SoftwareReport::new(Mode::Applied, items, total(&freed)))
}
