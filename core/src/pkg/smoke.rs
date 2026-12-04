//! Prueba de humo (12.8, paso 6) sobre un árbol de Mole ya desplegado, y las piezas que `doctor`
//! reutiliza (`nosudo_probe`, `mo_update_guard`). Todo corre con `mole_command` y un `sudo`
//! **registrador** en vez del falso: si Mole llama a `sudo`, queda anotado y la prueba falla.

use super::manifest::Manifest;
use super::util::TempDir;
use crate::backend::mole::{analyze_json, mole_command, run_captured, status_json};
use crate::backend::mole_map::action;
use crate::contract::Smoke;
use crate::error::Error;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::Duration;

/// Máximo por orden de la prueba.
const STEP_TIMEOUT: Duration = Duration::from_secs(30);
/// `clean --dry-run` con `HOME` vacío tarda unos 12 s en un Mac real.
const CLEAN_TIMEOUT: Duration = Duration::from_secs(180);

fn step_fail(step: &str, detail: impl Into<String>) -> Error {
    Error::CoreSmokeFailed {
        step: step.to_string(),
        detail: detail.into(),
    }
}

/// Directorio de `sudo` que anota sus argumentos y sale con 1.
pub struct Recorder {
    dir: TempDir,
    calls: PathBuf,
    /// Envoltorio de `mo` con aislamiento (ver [`Recorder::isolate`]); sin él, el `mo` del árbol.
    wrapper: Option<PathBuf>,
}

impl Recorder {
    pub fn new() -> Result<Recorder, Error> {
        let dir = TempDir::new_in(&std::env::temp_dir(), "crewdeck-smoke-")?;
        let shim = dir.path().join("bin");
        let calls = dir.path().join("sudo.calls");
        let quoted = calls.to_string_lossy().into_owned();
        if quoted.contains('\'') {
            return Err(Error::Internal("TMPDIR con comillas simples".to_string()));
        }
        std::fs::create_dir(&shim)
            .map_err(|e| Error::Internal(format!("{}: {e}", shim.display())))?;
        let script = format!("#!/bin/sh\nprintf '%s\\n' \"$*\" >> '{quoted}'\nexit 1\n");
        let sudo = shim.join("sudo");
        std::fs::write(&sudo, script)
            .and_then(|()| std::fs::set_permissions(&sudo, std::fs::Permissions::from_mode(0o755)))
            .map_err(|e| Error::Internal(format!("{}: {e}", sudo.display())))?;
        Ok(Recorder {
            dir,
            calls,
            wrapper: None,
        })
    }

    /// Aislamiento para código que Crewdeck no ha probado: todo `mo` de la prueba sale por un
    /// envoltorio que fija `HOME` en una carpeta de scratch (dentro de este registrador, que se
    /// borra al terminar) y, en macOS, lo ejecuta con `sandbox-exec` negando toda la red
    /// (`(deny network*)`). `sudo` ya es el falso de siempre (`MOLE_NO_SUDO=1` y el registrador
    /// delante en el `PATH`). Límites reales: NO es un contenedor; el código sigue pudiendo leer
    /// y escribir ficheros del usuario fuera de `HOME` (solo cambia `HOME`, no hay un sandbox de
    /// ficheros) y fuera de macOS (solo pruebas) no hay aislamiento de red.
    pub fn isolate(&mut self, tree: &Path, m: &Manifest) -> Result<(), Error> {
        let mo = std::fs::canonicalize(mo_path(tree, m))
            .map_err(|e| Error::Internal(format!("{}: {e}", mo_path(tree, m).display())))?;
        let home = self.dir.path().join("home");
        std::fs::create_dir_all(&home)
            .map_err(|e| Error::Internal(format!("{}: {e}", home.display())))?;
        let sandbox = cfg!(target_os = "macos");
        if sandbox && !Path::new(SANDBOX_EXEC).exists() {
            return Err(step_fail(
                "isolation",
                format!("falta {SANDBOX_EXEC}: no se puede probar código no probado sin red"),
            ));
        }
        let script = isolation_script(&home, &mo, sandbox)?;
        let dir = self.dir.path().join("iso");
        std::fs::create_dir(&dir)
            .map_err(|e| Error::Internal(format!("{}: {e}", dir.display())))?;
        let wrapper = dir.join("mo");
        std::fs::write(&wrapper, script)
            .and_then(|()| {
                std::fs::set_permissions(&wrapper, std::fs::Permissions::from_mode(0o755))
            })
            .map_err(|e| Error::Internal(format!("{}: {e}", wrapper.display())))?;
        self.wrapper = Some(wrapper);
        Ok(())
    }

    /// El `mo` que ejecuta la prueba: el envoltorio aislado si lo hay.
    fn mo(&self, tree: &Path, m: &Manifest) -> PathBuf {
        self.wrapper.clone().unwrap_or_else(|| mo_path(tree, m))
    }

    pub fn shim_dir(&self) -> PathBuf {
        self.dir.path().join("bin")
    }

    /// Carpeta con 3 ficheros para `analyze`.
    fn sample_dir(&self) -> Result<PathBuf, Error> {
        let d = self.dir.path().join("muestra");
        std::fs::create_dir(&d).map_err(|e| Error::Internal(format!("{}: {e}", d.display())))?;
        for (n, name) in ["a.txt", "b.txt", "c.txt"].iter().enumerate() {
            std::fs::write(d.join(name), vec![b'x'; 1024 * (n + 1)])
                .map_err(|e| Error::Internal(format!("{}: {e}", d.display())))?;
        }
        Ok(d)
    }

    fn calls(&self) -> String {
        std::fs::read_to_string(&self.calls).unwrap_or_default()
    }

    /// Como `assert_silent`, pero admite los sondeos `sudo -n …` que hace Mole en macOS al
    /// preparar `clean` (`-n -v`, `-n lsof …`): `-n` no pregunta ni escala nunca y el falso
    /// sale con 1, así que Mole concluye «sin privilegios» (`needs_privileges`). Cualquier otra
    /// llamada a `sudo` sigue siendo un fallo.
    fn assert_only_probes(&self, step: &str) -> Result<(), Error> {
        let c = self.calls();
        match c
            .lines()
            .find(|l| !l.trim().is_empty() && !l.starts_with("-n "))
        {
            None => Ok(()),
            Some(l) => Err(step_fail(step, format!("Mole llamó a sudo: {l}"))),
        }
    }

    fn assert_silent(&self, step: &str) -> Result<(), Error> {
        let c = self.calls();
        if c.trim().is_empty() {
            Ok(())
        } else {
            Err(step_fail(step, format!("Mole llamó a sudo: {}", c.trim())))
        }
    }
}

fn mo_path(tree: &Path, m: &Manifest) -> PathBuf {
    tree.join(&m.entrypoint)
}

const SANDBOX_EXEC: &str = "/usr/bin/sandbox-exec";
const NO_NETWORK_PROFILE: &str = "(version 1)(allow default)(deny network*)";

/// Texto del envoltorio de `mo`: `HOME` de scratch y, con `sandbox`, sin red.
pub(super) fn isolation_script(home: &Path, mo: &Path, sandbox: bool) -> Result<String, Error> {
    let (home, mo) = (home.to_string_lossy(), mo.to_string_lossy());
    if home.contains('\'') || mo.contains('\'') {
        return Err(Error::Internal("ruta con comillas simples".to_string()));
    }
    let run = if sandbox {
        format!("exec {SANDBOX_EXEC} -p '{NO_NETWORK_PROFILE}' '{mo}' \"$@\"")
    } else {
        format!("exec '{mo}' \"$@\"")
    };
    Ok(format!("#!/bin/sh\nHOME='{home}'\nexport HOME\n{run}\n"))
}

/// `mo --version` contiene la versión de Mole del manifiesto.
pub fn check_version(tree: &Path, m: &Manifest, rec: &Recorder) -> Result<(), Error> {
    let mut cmd = mole_command(&rec.mo(tree, m), &rec.shim_dir());
    cmd.arg("--version");
    let cap = run_captured(cmd, STEP_TIMEOUT).map_err(|e| step_fail("version", e.to_string()))?;
    let out = String::from_utf8_lossy(&cap.stdout);
    if cap.status.success() && out.contains(&m.mole.version) {
        Ok(())
    } else {
        Err(step_fail(
            "version",
            format!(
                "`mo --version` no dice {} (salida: {})",
                m.mole.version,
                out.lines().next().unwrap_or("vacía")
            ),
        ))
    }
}

/// `status --json` ejecuta y mapea sin error.
pub fn check_status(tree: &Path, m: &Manifest, rec: &Recorder) -> Result<(), Error> {
    status_json(&rec.mo(tree, m), &rec.shim_dir())
        .map(|_| ())
        .map_err(|e| step_fail("status_json", e.to_string()))
}

/// `analyze --json` sobre una carpeta de 3 ficheros devuelve 3 entradas.
pub fn check_analyze(tree: &Path, m: &Manifest, rec: &Recorder) -> Result<(), Error> {
    let dir = rec.sample_dir()?;
    let a = analyze_json(&rec.mo(tree, m), &rec.shim_dir(), &dir)
        .map_err(|e| step_fail("analyze_json", e.to_string()))?;
    if a.entries.len() == 3 {
        Ok(())
    } else {
        Err(step_fail(
            "analyze_json",
            format!("se esperaban 3 entradas y llegaron {}", a.entries.len()),
        ))
    }
}

/// El registrador sigue vacío; en Linux, además, `mole_sudo_ready` se niega con
/// `MOLE_NO_SUDO=1` sin llamar a `sudo` (el parche 0001).
pub fn check_sudo_blocked(tree: &Path, m: &Manifest, rec: &Recorder) -> Result<(), Error> {
    if m.os == "linux" {
        let mut cmd = mole_command(Path::new("bash"), &rec.shim_dir());
        cmd.arg("-c")
            .arg(
                "cd \"$1\" && . lib/core/common.sh || exit 99; \
                 if mole_sudo_ready; then echo ready; else echo blocked; fi",
            )
            .arg("_")
            .arg(tree);
        let cap = run_captured(cmd, STEP_TIMEOUT)
            .map_err(|e| step_fail("sudo_blocked", e.to_string()))?;
        if !String::from_utf8_lossy(&cap.stdout)
            .lines()
            .any(|l| l == "blocked")
        {
            return Err(step_fail(
                "sudo_blocked",
                "mole_sudo_ready no se negó con MOLE_NO_SUDO=1",
            ));
        }
    }
    rec.assert_silent("sudo_blocked")
}

fn contains(file: &Path, needle: &str) -> bool {
    std::fs::read_to_string(file).is_ok_and(|t| t.contains(needle))
}

/// La guarda de `mo update` está en su sitio: Linux, `mole_runs_installed_tree` en
/// `bin/update.sh` y definida en `lib/core/base.sh`; macOS, la guarda de P-18 en
/// `lib/manage/update.sh`. Se mira el contenido (ya verificado por SHA256) y no se ejecuta
/// `mo update`: si faltara la guarda, ejecutarlo tocaría la red.
pub fn check_update_guard(tree: &Path, m: &Manifest) -> Result<(), Error> {
    let ok = if m.os == "macos" {
        contains(&tree.join("lib/manage/update.sh"), "Managed by Crewdeck")
    } else {
        contains(&tree.join("bin/update.sh"), "if ! mole_runs_installed_tree")
            && contains(&tree.join("lib/core/base.sh"), "mole_runs_installed_tree()")
    };
    if ok {
        Ok(())
    } else {
        Err(step_fail(
            "update_guard",
            "falta la guarda contra `mo update` en el árbol",
        ))
    }
}

/// `nosudo_probe` de `doctor`: `mo --version` y `status --json` con el registrador, y que
/// ninguna llamada a `sudo` haya quedado anotada.
pub fn probe_nosudo(tree: &Path, m: &Manifest) -> Result<(), Error> {
    let rec = Recorder::new()?;
    check_version(tree, m, &rec)?;
    check_status(tree, m, &rec)?;
    check_sudo_blocked(tree, m, &rec)
}

/// `mo clean --dry-run --json` con `HOME` de scratch (vacío, dentro del directorio del
/// registrador) sale con el emisor v1 del contrato (`emitter_version`, `command`, `mode`) y sin
/// escalar con `sudo` (solo se admiten sondeos `-n`). Es la prueba de que los parches de Crewdeck siguen dando la salida JSON.
pub fn check_clean(tree: &Path, m: &Manifest, rec: &Recorder) -> Result<(), Error> {
    let home = rec.dir.path().join("home");
    std::fs::create_dir_all(&home)
        .map_err(|e| Error::Internal(format!("{}: {e}", home.display())))?;
    let mut cmd = mole_command(&rec.mo(tree, m), &rec.shim_dir());
    cmd.env("HOME", &home)
        .args(["clean", "--dry-run", "--json"]);
    let cap =
        run_captured(cmd, CLEAN_TIMEOUT).map_err(|e| step_fail("clean_json", e.to_string()))?;
    if cap.stdout.trim_ascii().is_empty() {
        return Err(step_fail(
            "clean_json",
            format!(
                "`mo clean --dry-run --json` no imprimió nada (salida {:?}): ¿falta el parche del emisor JSON?",
                cap.status.code()
            ),
        ));
    }
    action::map(&cap.stdout, "clean", crate::contract::Mode::Preview)
        .map_err(|e| step_fail("clean_json", e.to_string()))?;
    rec.assert_only_probes("clean_json")
}

/// Los cinco pasos, en este orden; el primero que falla corta. Con `deep` (instalación desde la
/// release oficial) se añade `check_clean`.
pub fn run(tree: &Path, m: &Manifest, deep: bool) -> Result<Smoke, Error> {
    run_opts(tree, m, deep, false)
}

/// Como [`run`]; con `isolate` (tag no probado) cada `mo` corre con `HOME` de scratch y sin red
/// (ver [`Recorder::isolate`]).
pub fn run_opts(tree: &Path, m: &Manifest, deep: bool, isolate: bool) -> Result<Smoke, Error> {
    let mut rec = Recorder::new()?;
    if isolate {
        rec.isolate(tree, m)?;
    }
    check_version(tree, m, &rec)?;
    check_status(tree, m, &rec)?;
    check_analyze(tree, m, &rec)?;
    check_sudo_blocked(tree, m, &rec)?;
    check_update_guard(tree, m)?;
    if deep {
        check_clean(tree, m, &rec)?;
    }
    Ok(Smoke {
        version: true,
        status_json: true,
        analyze_json: true,
        sudo_blocked: true,
        update_guard: true,
        clean_json: deep.then_some(true),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn isolation_script_sets_a_scratch_home_and_denies_the_network_only_with_a_sandbox() {
        let (home, mo) = (Path::new("/tmp/x/home"), Path::new("/tmp/t/mo"));
        let mac = isolation_script(home, mo, true).unwrap();
        assert_eq!(
            mac,
            "#!/bin/sh\nHOME='/tmp/x/home'\nexport HOME\nexec /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' '/tmp/t/mo' \"$@\"\n"
        );
        let other = isolation_script(home, mo, false).unwrap();
        assert!(other.contains("HOME='/tmp/x/home'") && !other.contains("sandbox-exec"));
        assert!(isolation_script(Path::new("/tmp/it's"), mo, true).is_err());
    }
}
