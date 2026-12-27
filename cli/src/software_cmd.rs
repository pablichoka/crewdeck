//! `crewdeck software leftovers|uninstall` (contracts/v1.md §5.5 y §5.6): desinstalar con restos a la
//! Papelera. Vive en su módulo para no mezclarse con el resto de `main.rs`.

use super::{emit, Error};
use clap::Subcommand;
use crewdeck_core::contract::{ItemStatus, Mode};
use crewdeck_core::software::{self, LeftoversReport, UninstallReport};
use std::io::Write;
use std::path::PathBuf;

#[derive(Subcommand, Debug)]
pub enum SoftwareCommand {
    /// Restos candidatos de una app (solo lectura): ruta del .app o bundle id.
    Leftovers { app: String },
    /// Mueve a la Papelera el .app y los restos de --items. Sin --apply es la vista previa.
    Uninstall {
        app: String,
        /// Restos a mover (rutas de `software leftovers`); sin ellos solo se mueve el .app.
        #[arg(long, value_name = "RUTA", num_args = 1.., action = clap::ArgAction::Append)]
        items: Vec<PathBuf>,
        #[arg(long)]
        apply: bool,
        /// Con --apply: el texto literal DESINSTALAR.
        #[arg(long, value_name = "TEXTO")]
        confirm: Option<String>,
        /// Si el .app pide administrador, moverlo con Finder (macOS pide la contraseña).
        #[arg(long)]
        finder_auth: bool,
    },
}

pub fn run(action: &SoftwareCommand, json: bool, out: &mut dyn Write) -> Result<i32, Error> {
    let loc = software::Locations::system()?;
    match action {
        SoftwareCommand::Leftovers { app } => {
            let info = software::resolve_app(&loc, app)?;
            emit(
                out,
                json,
                "software_leftovers",
                software::leftovers(&loc, &info)?,
                render_leftovers,
                0,
            )
        }
        SoftwareCommand::Uninstall {
            app,
            items,
            apply,
            confirm,
            finder_auth,
        } => {
            if *apply {
                software::install_cancel_handlers();
            }
            let r = software::uninstall_guarded(
                &loc,
                app,
                items,
                *apply,
                confirm.as_deref(),
                &software::cancel_requested,
                *finder_auth,
            )?;
            let code = r.exit_code();
            emit(out, json, "software_uninstall", r, render_uninstall, code)
        }
    }
}

fn render_leftovers(r: &LeftoversReport) -> String {
    let mut l = vec![format!(
        "{} ({}){}: {}, {}",
        r.app.name,
        r.app.bundle_id,
        if r.app.running { " EN EJECUCIÓN" } else { "" },
        r.app.path,
        human_bytes(r.app.size_bytes)
    )];
    for x in &r.leftovers {
        l.push(format!(
            "{} {:<10} {:<20} {:>10}  {}",
            if x.preselected { "[x]" } else { "[ ]" },
            format!("{:?}", x.confidence).to_lowercase(),
            x.category,
            human_bytes(x.size_bytes),
            x.path
        ));
    }
    for x in &r.excluded {
        l.push(format!("no ofrecido: {} ({})", x.path, x.reason));
    }
    if let Some(c) = &r.homebrew_cask {
        l.push(format!(
            "Homebrew: cask {} (`{}`)",
            c.token, c.uninstall_command
        ));
    }
    for x in &r.receipts {
        l.push(format!("Recibo de instalador: {} ({})", x.id, x.path));
    }
    l.push(format!(
        "Preseleccionado: {}",
        human_bytes(r.preselected_bytes)
    ));
    l.join("\n")
}

fn render_uninstall(r: &UninstallReport) -> String {
    let mut l = vec![format!(
        "{} de {}:",
        if r.mode == Mode::Preview {
            "Vista previa"
        } else {
            "Desinstalación"
        },
        r.app.name
    )];
    for i in &r.items {
        let st = match i.status {
            ItemStatus::Pending => "pendiente",
            ItemStatus::Done => "movido",
            ItemStatus::Skipped => "omitido",
            ItemStatus::Failed => "FALLO",
        };
        let extra = i
            .trash_path
            .as_ref()
            .map(|t| format!(" -> {t}"))
            .or_else(|| i.detail.as_ref().map(|d| format!(" ({d})")))
            .unwrap_or_default();
        l.push(format!("{st:<10} {}{extra}", i.path));
    }
    if r.cancelled {
        l.push("CANCELADO: lo movido está en la Papelera; el resto sigue pendiente".to_string());
    }
    if r.mode == Mode::Applied {
        l.push(format!("Liberado: {}", human_bytes(r.freed_bytes)));
    }
    if let Some(c) = &r.homebrew_cask {
        l.push(format!(
            "Aviso: Homebrew aún registra el cask {} (`{}`)",
            c.token, c.uninstall_command
        ));
    }
    l.join("\n")
}

fn human_bytes(b: u64) -> String {
    const U: [&str; 5] = ["B", "KB", "MB", "GB", "TB"];
    let (mut v, mut i) = (b as f64, 0);
    while v >= 1000.0 && i < U.len() - 1 {
        v /= 1000.0;
        i += 1;
    }
    if i == 0 {
        format!("{b} B")
    } else {
        format!("{v:.1} {}", U[i])
    }
}
