# Mole Linux: reconocimiento para Crewdeck (R2)

Tarjeta `t_f175e2e3` · ola A1 · plan v4, sección 6 A.2 · hecho el 2-12-2026.

## 0. Resumen

- Clon `~/Developer/Mole-linux`, rama local `crewdeck` desde `V0.8.0-linux` (commit `ad94984393f3`, coincide con el plan). Un commit propio encima: `c31396458f03a2b80d01af67f1909728bc3817a0` (el parche `0001-no-sudo`). Sin push, sin fork.
- `scripts/build-release.sh 0.8.0` compila en `golang:1.26.10-bookworm` los dos archivos (`aarch64` y `x86_64`), con `sha256sum -c` correcto (`mole-0.8.0-patched-SHA256SUMS.txt`).
- Muestras con y sin TTY, como usuario `u` (no root), en `debian:bookworm` arm64 nativo y `archlinux:latest` amd64 emulado (funcionó: no hubo que descartarlo). 10 comandos × 2 modos × 2 distros, todos salen con 0 y con stderr vacío.
- Parche: dos guardas (+1 línea cada una) y 4 casos nuevos de `bats` (3 en `tests/clean.bats`, 1 en `tests/uninstall.bats`). `bats tests/` pasa en Debian arm64 (281/281; Arch en 3.2). Los 4 casos nuevos **fallan sin el parche** (RED comprobado).
- No escalada: con `MOLE_NO_SUDO=1` y `sudo` NOPASSWD, `mo clean` real y `mo uninstall --yes xterm` dejan `/tmp/sudo.calls` con 0 líneas (Debian y Arch). Sin la variable: 5 llamadas en Debian y 4 en Arch.
- `mo update` y `mo remove` no hacen nada fuera de `~/.local/share/mole` (diff de todo `$HOME` vacío, 0 intentos de red/sudo en `--network none`).
- **Hallazgos que cambian el plan** (sección 8): `uninstall --list` solo lista paquetes con `.desktop` (un servidor sale vacío y en texto, no JSON), el JSON de la lista no trae el ámbito del Flatpak (user/system), `analyze --json` sin ruta no trae `large_files` ni `total_files`, el optimizador no imprime el resultado de cada tarea (solo el total) y el registrador del plan pierde el `-n`.

## 1. Compilación

```
git clone --branch linux https://github.com/tw93/Mole ~/Developer/Mole-linux
git -C ~/Developer/Mole-linux switch -c crewdeck V0.8.0-linux      # ad94984393f328100a1f9ba7dcb0d1dcdcd44782 (verificado con rev-parse V0.8.0-linux^{commit})
docker run --rm -v <copia del árbol>:/src -w /src golang:1.26.10-bookworm scripts/build-release.sh 0.8.0
```

- `go.mod`: `go 1.26.0`, `toolchain go1.26.10` → imagen `golang:1.26.10-bookworm` (existe).
- El árbol que se compila es `git archive HEAD` de `crewdeck` (con el parche) en una copia, para no ensuciar el clon con `release/`.
- Resultado: `mole-0.8.0-linux-aarch64.tar.gz` (3 970 568 B) y `mole-0.8.0-linux-x86_64.tar.gz` (4 366 661 B). SHA256 en `docs/recon/mole-0.8.0-patched-SHA256SUMS.txt` (no coinciden con los oficiales: llevamos parche; H-31). Salida completa: `docs/recon/build-release-transcript.txt`.
- Los binarios Go (`status-go`, `analyze-go`, `trash-go`) son estáticos (`CGO_ENABLED=0`): `status` y `analyze` no dependen de ningún paquete (97 claves JSON idénticas con y sin `procps`, `sqlite3`, `fontconfig`; ver 5).
- Instalación en las pruebas: `install.sh --archive <tar> --sums SHA256SUMS.txt` como `u` (árbol en `~/.local/share/mole`); Mole se ejecutó siempre desde `~/work`.

## 2. Muestras

Rutas: `contracts/samples/linux/{debian-arm64,arch-amd64}/<comando>/`. Cada carpeta lleva `command.txt`, `notty.{stdout,stderr,exit}` y `tty.{stdout,stderr,exit}`.

| Carpeta | Comando |
|---|---|
| `status-json` | `mo status --json` |
| `analyze-json-home` | `mo analyze --json $HOME` |
| `analyze-json` | `mo analyze --json` |
| `history-json` | `mo history --json` |
| `uninstall-list` | `mo uninstall --list` |
| `clean-dry-run` | `mo clean --dry-run` |
| `optimize-dry-run` | `mo optimize --dry-run` |
| `uninstall-dry-run-syspkg` | `mo uninstall --dry-run xterm` (paquete del sistema: apt en Debian, pacman en Arch) |
| `uninstall-dry-run-flatpak` | `mo uninstall --dry-run com.chez.GrafX2` (Flatpak de usuario) |
| `purge-dry-run` | `mo purge --dry-run` |
| `x-*` (solo `debian-arm64`, Debian pelado, sin apps) | `uninstall --list` vacío, `uninstall --dry-run no-such-app`, `uninstall --yes` sin nombre, `analyze --json /nonexistent/path`, `clean --bogus`, `--version` |

Cómo se tomaron:

- `MO_NO_OPLOG=1`, `timeout 300`, usuario `u` (uid 1000, sin sudo). Sin TTY: `</dev/null`, stdout y stderr a ficheros. Con TTY: `TERM=xterm-256color script -qec "cd ~/work && … timeout 300 mo …  2>tty.stderr; echo $? > tty.exit" /dev/null </dev/null > tty.stdout` (el stderr se redirige **dentro** del pty para que no se mezcle; sin eso `script` los junta). `TERM` se fija porque en Docker sin `-t` no existe y Mole apaga los colores con `TERM=dumb`/sin `TERM` útil (H-19).
- La salida con TTY lleva `\r\n` (el pty traduce `\n`): quitar `\r` antes de parsear. Los JSON salen igual con y sin TTY (`status --json`, `analyze --json`, `history --json`), **salvo `uninstall --list`**: con TTY imprime una tabla (`NAME  ACCEPTS  SOURCE  SIZE  LAST USED`), no JSON. Crewdeck debe llamarlo siempre sin TTY.
- Todos los comandos de la matriz salen con 0 y stderr vacío. Excepciones en los `x-*`: `analyze --json /nonexistent/path` sale 1 (`failed to scan directory: open /nonexistent/path: no such file or directory` en stderr), `clean --bogus` sale 1 (`Unknown option: --bogus`), `uninstall --yes` sin nombre sale 1 sin TTY (`Run mo uninstall in a terminal, or name the apps: mo uninstall <name>.`) y 0 con TTY (abre el selector; con stdin en EOF sale).
- Provisión de cada imagen (solo contenedor): Debian `apt-get install -y -qq sudo procps flatpak dbus ca-certificates xterm systemd` (el `-y` es solo de aprovisionamiento del contenedor; Mole nunca lo recibe); Arch `pacman -Syu --noconfirm --needed sudo procps-ng flatpak dbus xterm pacman-contrib util-linux`. Flatpak de usuario: `flatpak --user install flathub com.chez.GrafX2` (necesita `dbus-daemon --system` en marcha y, en Arch, quitar `org.freedesktop.Accounts.service`; los `bwrap: No permissions to create new namespace` de los triggers son inocuos). Detalle en `contracts/samples/linux/*/provision-flatpak.txt`, `environment.txt` y `docs/recon/r2-scripts/collect.sh`.
- Datos sintéticos (para que los pasos de sistema tengan qué medir): `~/.cache/pip`, `~/.npm`, miniaturas, `go-build`, Papelera, `~/Projects/{webapp,rustbin}`; un journal de 8 MB con `systemd-journald` arrancado a mano (los ficheros inventados no valen: `journalctl` los ignora) y `u` en el grupo `systemd-journal`; en Debian se borró `docker-clean` y las listas de apt, de modo que los 194 `.deb` en caché cuentan como «no longer downloadable» (71,1 MB: cifra inflada a propósito); en Arch, tres copias de `xterm` con versión menor para que `paccache -dk2` tenga candidatos (963 KB, 2 items). Nada de esto es de la salida real de una máquina del usuario.

## 3. Parche `0001-no-sudo` y `bats`

`out/vendor/patches/linux/0001-no-sudo.patch` = `git format-patch -1 --stdout` del commit `c31396458f03a2b80d01af67f1909728bc3817a0` en `crewdeck` (4 ficheros, +58 líneas, 0 borradas):

- `lib/core/common.sh`, primera línea de `mole_sudo_ready` (línea 30 con el parche): `[[ "${MOLE_NO_SUDO:-}" == 1 ]] && { MOLE_SUDO_FAILED=true; return 1; }`.
- `bin/clean.sh`, en `prompt_for_system_clean` tras la guarda de `DRY_RUN` (línea 598 con el parche): `[[ "${MOLE_NO_SUDO:-}" == 1 ]] && return 0`.
- `tests/clean.bats` (+34): `mole_sudo_ready` rechaza sin llamar a `sudo` aunque `sudo` funcionaría (y con `MOLE_NO_SUDO=0` sigue como antes); `prompt_for_system_clean` vuelve sin tocar `sudo` y deja `SYSTEM_READY=false` (y sin la variable lo toma en silencio); un `clean.sh` real con `sudo` que funcionaría no lo llama y dice `skipped without sudo`.
- `tests/uninstall.bats` (+22): `remove_packages` con pacman, apt, Flatpak de sistema y Flatpak de usuario: no llama a `sudo`, no toca el Flatpak de sistema, quita el de usuario y muestra una sola línea `Needs admin access, not removed: tool gimp org.d.Four`.
- Solo esas dos guardas: no se toca ninguna regla de seguridad (lista blanca, rutas protegidas, papelera, etc.). Los demás `sudo` (`sudo paccache`, `sudo apt-get autoclean`, `sudo journalctl`, `sudo pacman -Rns`, `sudo apt-get remove`, `sudo snap remove`, `sudo flatpak`) pasan todos por `mole_sudo_ready` / `SYSTEM_READY` (las únicas sondas `sudo -n true` directas son `clean.sh:599` y `common.sh:31`, ambas tapadas).

### 3.1 RED/GREEN

- `git am` del parche sobre un clon limpio de `V0.8.0-linux` aplica sin conflictos (comprobado; es lo que hará `build-mole.sh`).
- Sin las guardas (los dos ficheros de código revertidos en una copia dentro del contenedor, tests nuevos conservados): `bats --filter MOLE_NO_SUDO tests/` → **4 `not ok` de 4** (`docs/recon/bats-red-unpatched.txt`).
- Con el parche: los 4 `ok`.

### 3.2 `bats tests/` completo

- Debian bookworm arm64 (`golang:1.26.10-bookworm` + `apt-get install bats shellcheck sqlite3 sudo procps python3 make git util-linux`, usuario `mole`, `make build` antes): **281 ok, 0 not ok** (Bats 1.8.2; 2 con `# skip` por entorno: locale GBK y user namespaces). TAP: `docs/recon/bats/bats-debian-arm64.tap`. Línea base sin parche = 277 casos; ahora 281 (+4).
- Arch amd64 emulado (el entorno de la CI de upstream, `.github/workflows/test.yml`: `pacman -S bash bats git go make procps-ng python shellcheck sqlite sudo`, usuario `mole`, `make build`; Bats 1.14.0, Go 1.27.4 de Arch): **280 ok, 1 not ok**. El único fallo es `a redirected cache folder is named once and left alone` (`tests/clean.bats:531`, cuenta líneas `is redirected elsewhere`); **falla igual en `V0.8.0-linux` sin tocar** (mismo contenedor, `docs/recon/bats/bats-arch-redirected-cache-check.txt`), así que no es del parche: es un fallo del entorno Arch actual o de upstream, no investigado (fuera de alcance; el parche no toca la rama de caché redirigida). Los 4 casos nuevos pasan en Arch. TAP: `docs/recon/bats/bats-arch-amd64.tap`.
- Resumen: Debian 281/281; Arch 280/281 con el fallo preexistente. «`bats` pasa con el parche» se cumple en Debian y no empeora Arch.

## 4. Prueba de no escalada

Contenedor `debian:bookworm` arm64, usuario `u` con `u ALL=(ALL) NOPASSWD:ALL`, `/usr/bin/sudo` = registrador que anota sus argumentos en `/tmp/sudo.calls` y ejecuta `/usr/bin/sudo.real`. Transcripciones: `docs/recon/no-escalation-with-MOLE_NO_SUDO.txt` y `docs/recon/no-escalation-control-without-variable.txt`. Script: `docs/recon/r2-scripts/noescalation.sh`.

| | `MOLE_NO_SUDO=1` | sin la variable (control) |
|---|---|---|
| `sudo -n true` previo | `[exit=0]` (NOPASSWD funciona: Mole podría escalar) | igual |
| `mo clean </dev/null` | `Package cache · skipped without sudo`, sale 0 | `Package cache, old package files · 34 items, 8.9MB (no longer downloadable)`, sale 0 |
| `/tmp/sudo.calls` tras `mo clean` | **0 líneas** | `-n true`, `-n true`, `apt-get autoclean` |
| `mo uninstall --yes xterm </dev/null` | `⚙ apt removes xterm` + `◎ Needs admin access, not removed: xterm`, `Nothing was removed`, sale 1; `xterm` sigue instalado | llama a `sudo apt-get remove -- xterm`; apt pide su confirmación y sin TTY aborta (`Abort.`), sale 1 |
| `/tmp/sudo.calls` al final | **0 líneas** → `RESULT: OK` | 5 líneas (`-n true` ×3, `apt-get autoclean`, `apt-get remove -- xterm`) → `RESULT: NOT empty` |

Repetido en Arch amd64 (`docs/recon/arch-real-run-labels.txt`, pacman): con la variable, `/tmp/sudo.calls` = 0 líneas y `Package cache and journal · skipped without sudo` / `Needs admin access, not removed: xterm`; sin ella, `-n true` ×2, `paccache -rk2`, `journalctl --vacuum-time=2weeks` (4 líneas) y el aviso `Package cache, older versions · 2 items, 963KB (keeps 2)`.

Detalle del plan que hay que corregir: el registrador de la sección 4 usa `echo "$@" >> /tmp/sudo.calls`; `echo -n true` interpreta `-n` como opción y escribe `true` sin salto de línea (las llamadas salían pegadas: `truetrueapt-get autoclean`). El archivo no queda vacío igualmente, pero R5/R9 deberían usar `printf '%s\n' "$*" >> /tmp/sudo.calls` (así lo hacen mis scripts).

## 5. Dependencias mínimas de Mole en la máquina

Método: tres escalones sobre la imagen pelada (`docs/recon/deps/{debian-arm64,arch-amd64}/{0-bare,1-procps,2-…}/`, salidas de `status`, `analyze`, `clean --dry-run`, `optimize --dry-run`, `uninstall --list`, `purge --dry-run`) con `BASH_ENV` que registra cualquier comando que un script de Mole intente y no exista (salió vacío siempre: Mole protege cada herramienta con `command -v`), más `strace -f -e execve` de cada subcomando en Debian (`executed-binaries-by-package.txt`).

**Imprescindibles (ya vienen en `debian:bookworm` y en la base de Arch):** `bash` (probado con 5.2.15 y 5.3.20; no encontré construcciones de bash ≥ 4.3 con `grep`, pero no se probó con bash 4.x), `coreutils` (`cat date df du head id mktemp pwd readlink rm sort stat timeout tr cut dirname`…), `findutils` (`find`, `xargs`), `grep`, `sed`, `mawk` o `gawk` (`awk`), `util-linux` (`findmnt`, `lsblk`), `libc-bin` (`getent`), `ncurses-bin` (`tput`, protegido por `command -v`), `dpkg` + `apt` (Debian: `dpkg`, `dpkg-query`, `apt-get`) o `pacman` (Arch). `status` y `analyze` no ejecutan nada externo que haga falta (Go estático, `/proc` y `/sys`).

**Exigido de verdad: `procps`** (Debian: `apt-get install procps`; Arch: `procps-ng`, ya en la base). Sin `pgrep`, `clean` no puede saber si el dueño de una regla está corriendo y **omite las reglas de caché**: en `0-bare` de Debian `npm cache`, `pip cache` y `Go build cache` salen como `skipped (process state unknown)` y `Potential space` baja de 5 a 2 items. Con `procps` aparecen (`1-procps`). `optimize` no cambia.

**Opcionales (solo cambian lo que `optimize`/`clean` ven):**

| Paquete Debian / Arch | Qué cambia sin él (medido) |
|---|---|
| `sqlite3` / `sqlite` | `optimize`: `Browser databases skipped, sqlite3 is not installed` (tarea `unavailable`); con él `No browser databases found` (`unchanged`). Arch base ya lo trae. |
| `fontconfig` | `optimize`: `Font cache skipped, fontconfig is not installed` (`unavailable`); con él `Font cache refreshed`, que en `--dry-run` cuenta como **`Would apply 1 optimization`** (la única tarea «accionable» en un servidor con fontconfig). |
| `systemd` (`journalctl`, `systemctl`) / ya en Arch | Sin `journalctl` no hay fila `Journal logs older than 2 weeks` ni se menciona en `skipped without sudo`. Dentro de un contenedor `Failed Services`/`Power Management` salen `unavailable` aunque esté instalado (no hay systemd en marcha). |
| `pacman-contrib` (Arch) | Sin `paccache` no hay fila `Package cache, older versions` ni se lista en `skipped without sudo`. |
| `flatpak`, `snapd` | Filas de Flatpak/Snap (`Unused Flatpak runtimes · would run flatpak uninstall --user --unused`) y apps Flatpak en `uninstall --list`. |
| `sudo`, `curl`, `git`, `go`, `python3`, `tar`/`gzip` | `sudo`: Crewdeck lo bloquea (P-08), no hace falta. `curl`: solo `install.sh` e `mo update` (Crewdeck no los usa). `git`/`go`: solo reglas de proyectos y `purge`. `python3`: solo los tests. `tar`/`gzip`: solo el instalador de Mole (lo desempaqueta Crewdeck). |

Resumen para `crewdeck doctor`: **Debian = `procps`** sobre la imagen mínima (más `sqlite3`, `fontconfig`, `systemd` si se quiere ver todo); **Arch = nada** sobre la base (más `pacman-contrib` para la fila de pacman; `sqlite` viene en la base, `fontconfig` no). Versiones usadas: `docs/recon/deps/*/package-versions.txt`.

Observación de contrato (R4): en los JSON de Go un número que vale `0` sale como entero (`0`) y otro como flotante (`29.52…`), p. ej. `cpu.per_core[]`, `network[].rx_rate_mbs`, `memory.psi.*_avg10`: el esquema Rust debe leer `f64` desde ambos.

## 6. Etiquetas de los pasos que piden root (C-16 confirmado)

Funciones y líneas en `V0.8.0-linux` **sin parche** (con el parche, `clean.sh` desde la línea 598 y `common.sh` desde la 30 suben +1).

### 6.1 `mo clean`

| Etiqueta exacta | Cuándo | Dónde |
|---|---|---|
| `Package cache, older versions · N items, SIZE (keeps 2) dry` (con nota `(keeps 2, freed as snapshots rotate)` si hay snapshots) | Vista previa, Arch con `paccache` y >2 versiones. `report_line`, medido sin sudo con `paccache -dk2` | `bin/clean.sh:792` (real: `:795`, `sudo paccache -rk2`) |
| `Package cache, old package files · N items, SIZE (no longer downloadable) dry` | Vista previa, Debian/Ubuntu con `apt-get` y `dpkg`. Medido sin sudo con `apt-get -s autoclean` | `bin/clean.sh:870` (real: `:873`, `sudo apt-get autoclean`) |
| `Journal logs older than 2 weeks · journal uses SIZE now` | Vista previa. **No es un `report_line` ni cuenta en `Potential space`**: es `skip_line` (○ gris, sin `dry`) y `SIZE` es todo el journal, no lo que se liberaría. Solo sale si `journalctl --disk-usage` (usuario) devuelve >0, o sea si `u` está en `systemd-journal` o `adm` | `bin/clean.sh:814`; real: `Journal logs older than 2 weeks · SIZE` en `:821` (`sudo journalctl --vacuum-time=2weeks`), solo si algo se libera |
| `<Package cache and journal \| Package cache \| Journal> · skipped without sudo` | Real sin sudo (la lista depende de las herramientas: `sudo_items_label`, `clean.sh:575`) | `bin/clean.sh:753` |
| `Package cache · skipped while pacman is running`, `… while apt or dpkg is running`, `<label> · skipped (whitelist)` | Variantes del mismo paso | `clean.sh:773, 858, 771, 852, 811` |

Medido: Debian `clean --dry-run` → `Package cache, old package files · 194 items, 71.1MB (no longer downloadable) dry` y `Journal logs older than 2 weeks · journal uses 8.4MB now`; Arch → `Package cache, older versions · 2 items, 963KB (keeps 2) dry` y el journal. Real sin sudo: Debian pelado `Package cache · skipped without sudo`; Debian/Arch con journalctl `Package cache and journal · skipped without sudo`. Las tres etiquetas de C-16 existen tal cual: `Package cache, older versions`, `Package cache, old package files`, `Journal logs older than 2 weeks`.

Correcciones a H-14/C-16: (a) el tamaño del journal es el total, no el liberable; (b) la fila del journal depende de permisos de lectura, no solo de tener `journalctl`; (c) el texto de `skipped without sudo` cambia con las herramientas instaladas (`Package cache`, `Journal`, `Package cache and journal`), así que Crewdeck debe reconocer la **cola** ` · skipped without sudo`, no una línea fija; (d) con `MOLE_NO_SUDO=1` en vista previa el comportamiento es idéntico al de siempre (`DRY_RUN` vuelve antes en `prompt_for_system_clean`).

Avisos con comando de root (`review_line`, nunca ejecutados, informativos): `Unused Flatpak runtimes (system) · sudo flatpak uninstall --system --unused` (`clean.sh:676`), `Core dumps · N dumps, SIZE, sudo rm /var/lib/systemd/coredump/core.*` (`:688`), `<Docker/Podman> reclaimable · SIZE, <tool> system prune` (`:736`, sin sudo), `Snap previous revisions · …, sudo snap remove <name>` (`:904`).

TTY real (no `--dry-run`): `prompt_for_system_clean` (`clean.sh:596-640`) pregunta `<Package cache and journal need sudo>. Enter continue, Space skip:` y con `sudo -n true` ya válido toma sudo sin preguntar (`Admin access already available`, `:599-601`). Con `MOLE_NO_SUDO=1` vuelve sin tocar nada (la guarda nueva). No se ejecutó con TTY real: las pruebas reales fueron sin TTY, y la secuencia con TTY la cubre `tests/clean_sudo_gate_pty.py` de upstream (pasa en `bats`).

### 6.2 `mo uninstall`

- Anuncio previo: `⚙ pacman removes <pkgs> and the dependencies only they use`, `⚙ apt removes <pkgs>`, `⚙ snap removes <id>`, `⚙ flatpak removes <id> from the <scope> installation` (`bin/uninstall.sh:604-700`, `ICON_ADMIN` = `⚙`).
- Sin sudo: `◎ Needs admin access, not removed: <ids separados por espacio>` (`uninstall.sh:730`; ids = `uninstall_name`: nombre de paquete, id de snap o id de Flatpak) y cierre `Nothing was removed` / `Not removed: N app(s)`.
- **Código de salida**: la función termina con `[[ ${#REMOVED[@]} -gt 0 ]]` (`uninstall.sh:984`): **1 si no se quitó nada** (medido con `Needs admin access` solo, en Debian y Arch) y 0 si se quitó algo. Un `--yes` con mezcla (Flatpak de usuario + apt) saldría 0 aunque haya `Needs admin access` (por lectura del código, `uninstall.sh:984`; no se ejecutó la mezcla); R5 debe leer el texto además del código.
- Vista previa (`--dry-run`): no imprime nada de sudo (`➤ XTerm apt · 2.5MB` … `Would remove: 1 app`). En pacman añade `pacman also removes the dependencies only these use: …`.
- Orden de ejecución sin TTY: `--yes` es obligatorio; apt conserva su confirmación (en el control salió `Do you want to continue? [Y/n] Abort.`).

### 6.3 `mo optimize`

No usa sudo; solo imprime avisos con el comando (`opt_hint`, `lib/optimize/tasks.sh`): `sudo pacman -Rns <name>` (`:422`), `sudo rm <lock>` (`:459`), `sudo systemctl enable --now fstrim.timer` (`:678`), `sudo systemctl disable --now …` (`:706`), `sudo apt autoremove` (`:832`), `sudo apt purge <name>` (`:858`). Ninguno se ejecuta.

## 7. Filas de la tabla 7.2 que aparecen de verdad (confirma H-24, con matices)

Fuente: `contracts/samples/linux/*/clean-dry-run` y `optimize-dry-run`, y `docs/recon/deps/*`. Datos de prueba creados: los de la sección 2. Sin escritorio ni navegadores.

`clean --dry-run`: las **ocho cabeceras** (`Browsers`, `User caches`, `Apps`, `Developer tools`, `Games`, `Package builds`, `Trash`, `System`) salen **siempre**, con `✓ Nothing to tidy` si no hay filas. Filas reales por número de la 7.2:

| # | Fila | Resultado |
|---|---|---|
| 2, 3, 6, 8 | Navegadores, Electron, Juegos, builds de AUR | Solo la cabecera con `Nothing to tidy` (inerte, como decía H-24). |
| 4 | Otras apps | `Thumbnails · 1.1MB dry` aparece porque creé `~/.cache/thumbnails`; el resto inerte. |
| 5 | Shaders de GPU | No aparece (solo con `--gpu-shaders`). |
| 7 | Herramientas de desarrollo | `npm cache`, `pip cache`, `Go build cache` aparecen **si existe la carpeta** (y si hay `procps`, ver 5). |
| 9 | Flatpak | `Unused Flatpak runtimes · would run flatpak uninstall --user --unused` solo con Flatpak de usuario instalado. |
| 10 | Snap | No aparece. |
| 11 | Papelera | Cabecera siempre; `Trash · 2.1MB dry` si hay algo. |
| 12 | Cachés desconocidas, core dumps, contenedores | No aparecen sin datos. |
| 13 | Pasos de sistema | Aparecen (ver 6.1) cuando existen `apt-get`+`dpkg` / `paccache` / `journalctl` legible. |

`optimize --dry-run`: **todas las tareas imprimen su cabecera siempre** (Debian: 13, Arch: 15; coincide con el resumen `9 unchanged | 4 unavailable` y `12 unchanged | 2 unavailable | 1 …`). Una tarea inerte no desaparece: sale con una línea gris `○ No personal launchers to refresh`, `○ Browser databases skipped, sqlite3 is not installed`, etc. Por tanto «recortar» una fila de optimize (14, 15, 16, 21) no quita ruido salvo que se quite la tarea; el ruido ya es una línea. Medido: 14 `Font Cache Refresh` (`unavailable` sin `fontconfig`; `applied` con él), 15 `App Launchers` + `Autostart Entries` (`unchanged`), 16 `Icon Cache Refresh` (`unchanged`), 17 `Browser Databases` (`unavailable` sin `sqlite3`, `unchanged` con él), 18 `Failed Services` y 21 `Power Management` y 20 `Disk TRIM` (`unavailable`: **no evaluables en contenedor**, no prueban nada sobre un servidor real), 19 (apt: `Unneeded Packages`, `Leftover Package Configs`, `Pending Config Merges`; Arch: `Orphan Packages`, `Package Database Lock`, `Pending Config Merges`, `Packages To Rebuild`, `Unowned Files`; todas `unchanged` salvo `Packages To Rebuild` en mi Arch pelado, que marcó 4 paquetes de la propia imagen: `needs attention`), 22 `Home Folder Ownership` + `Broken Links` (`unchanged`). Hay además `Performance diagnosis` (cabecera fuera de las tareas, sin resultado).

`status` (23-25): `batteries: null`, `peripherals: []`, `gpu: []`, `sensors: null`, `thermal` todo a 0 en el contenedor. Eso confirma «listas vacías», no que el servidor real las tenga vacías.

`uninstall` (26, 27): **corrección importante**, ver 8.1. `purge` (28): `~/Projects/rustbin  3.2MB | target  1mo ago` (necesita carpeta bajo `~/Projects`, `~/dev`, `~/Code`, etc.; `lib/purge/scan.sh:77`); sin carpetas, `No project folders found. Add yours with mo purge --paths`. `history` (29): `{"logs":{"operations":"…"},"limit":20,"sessions":[],"operations":[]}` (vacío con `MO_NO_OPLOG=1`).

Conclusión: H-24 **se confirma para `clean`** (reglas inertes = cabecera `Nothing to tidy`, 0 filas) y **se matiza para `optimize`** (ninguna tarea se oculta: todas salen y se informan como `unchanged`/`unavailable`). La recomendación del plan (niveles 0 y 1 solo) no cambia.

## 8. Discrepancias del plan con la realidad

1. **H-17 / C-14 `software` en un servidor.** `mo uninstall --list` solo incluye paquetes explícitamente instalados **que traen un `.desktop` visible** (`lib/uninstall/inventory.sh:1-8, 99-100, 166-171`), más Flatpak, AppImage, webapps y huérfanos. Medido: con `jq`, `tree` y `xterm` instalados salen solo `xterm`; `mo uninstall --dry-run jq` → `No installed app named "jq"` (sale 1). En un servidor sin escritorio la lista será vacía. Evidencia: `docs/recon/uninstall-list-no-desktop-packages.txt`.
2. **Lista vacía = texto, no JSON.** `uninstall --list` sin apps imprime `No removable apps found.` (sale 0, `bin/uninstall.sh:885`), no `[]`. Con apps y sin TTY, JSON. Con TTY, tabla. (muestras `x-uninstall-list-empty`.)
3. **C-14 `needs_privileges` de Flatpak.** El JSON de la lista (`print_list`, `bin/uninstall.sh:186-211`) **no incluye `scope`** (user/system/custom) aunque el inventario lo conoce (`APP_SCOPE`). Un Flatpak de sistema y uno de usuario salen iguales (`kind: flatpak`); solo el primero necesita root. Opciones: parche 0002 de una línea que añada `"scope"` a `print_list`, o tratar todo Flatpak como «puede necesitar privilegios» y leer `Needs admin access` del resultado. Lo decide el orquestador; no se hizo (fuera del alcance «solo dos guardas»).
4. **H-16 `analyze --json` sin ruta.** Trae `scan_status` (`partial`), `path` (`/`), `overview: true`, `entries[]` y `total_size`, **sin `large_files` ni `total_files`**. Con ruta explícita sí trae `large_files[]{name,path,size}`, `total_size`, `total_files` y `overview: false`. Las entradas de `entries[]` en la vista general son carpetas con nombre (`Home`, `Flatpak (user)`, `System (/usr)`, `Variable Data (/var)`, `User Cache`, `npm Cache`, `Trash`, `pip Cache`, `Go Build Cache`, y en Arch `Pacman Package Cache`) con `insight: true` en las de caché.
5. **H-15 `status`.** Coincide: claves de primer nivel `collected_at, host, platform, uptime, uptime_seconds, procs, hardware, health_score, health_score_msg, cpu, gpu, memory, disks, trash_size, trash_approx, disk_io, network, network_history, proxy, batteries, peripherals, thermal, sensors, top_processes, top_apps, process_collected_at, process_stale, zombie_count, zombie_parents…`. `restart_reason` **ausente** (omitempty). `batteries`/`sensors` son `null` y `gpu`/`peripherals` `[]` (distinguir en `Option<Vec>`). `hardware.model` y `cpu_model` salen como cadena vacía `""` en Debian arm64 (`cpu_model` sí en Arch: `VirtualApple @ 2.50GHz`): tratar `""` como `None`. `hardware.os_version` = `Debian GNU/Linux 12 (bookworm), kernel 6.10.14-linuxkit` / `Arch Linux, kernel …`. `platform` = `debian 12.15` en Debian.
6. **H-14 / C-16**: ver 6.1 (a) a (d). Las tres etiquetas de C-16 están confirmadas.
7. **Resultado de cada tarea de `optimize` no se imprime** (solo el total al final): ver 9. Es el argumento principal a favor del emisor (D-05).
8. **Código de salida de `uninstall` sin sudo = 1** cuando no se quitó nada (6.2), y `0` en mezcla; C-08 de Crewdeck debe decidirlo por el texto.
9. **Registrador de sudo de la sección 4**: `echo "$@"` come `-n` (sección 4 de este informe).
10. **H-22 / `mo remove`**: confirmado, ver sección 10. Nota: `mo update` desde el árbol de Crewdeck **no llega a abrir red**; el mensaje es `This Mole runs from …/mole-0.8.0, not an installed copy, so mo update would install a second one. Update it yourself, or install with install.sh.` y `mo remove`, `…, not an installed copy; delete that folder yourself if you no longer need it.` (los dos salen 1).
11. **Docker/Arch emulado**: sí funciona (no hubo que descartar Arch). `pacman` necesita `DisableSandbox*` en `pacman.conf` (seccomp falla bajo emulación: `error restricting syscalls via seccomp: 22!`); `strace` no funciona bajo emulación amd64, por eso la lista de binarios ejecutados se midió en Debian.
12. **La plantilla de la ficha dice `scripts/build-release.sh 0.8.0` dentro de `golang:1.26`**: usé `golang:1.26.10-bookworm` (que el plan prefiere). Mismo resultado.

## 9. D-05 Linux: coste del emisor JSON frente a parsear texto

Referencias en `V0.8.0-linux` sin parche. `group_flush` no emite por sí mismo: llama a `report_line` y `skip_line` (`bin/clean.sh:179-190`), así que basta tocar esas dos.

### 9.1 `clean` (`bin/clean.sh`)

Lo que emite hoy y lo que perdería un parseador de texto:

| Función (línea) | Llamadas | Datos estructurados que ya tiene | Con texto (`NO_COLOR=1`) |
|---|---|---|---|
| `report_line` (51) | 8 (`182`, `507`, `659`, `792`, `795`, `821`, `870`, `873`) | `label`, `kb` exacto, `count`, `note`, `DRY_RUN` | Llega como `○/✓ label · N items, 71.1MB note dry`: tamaño **redondeado a 0,1 MB** (`bytes_to_human_kb`), `count` omitido si es 1, `dry` solo en vista previa |
| `skip_line` (65) | 12 (`185`, `449`, `482`, `647`, `651`, `753`, `771`, `773`, `811`, `814`, `852`, `858`) | solo una cadena `label · motivo` | `○ label · motivo`; mismo glifo `○` que las filas `dry` de `report_line` (`ICON_EMPTY` = `ICON_DRY_RUN` = `○`), se distingue por el sufijo ` dry` |
| `review_line` (72) | 5 (`540`, `676`, `688`, `736`, `904`) | una cadena (`label · detalle, comando`) | `⊙ …`; el comando de root va al final en gris (sin color queda mezclado) |
| `group_begin/note/flush` (172-190) | 7 `group_note` + 3 `group_flush` | todo pasa por `report_line`/`skip_line` | nada propio |
| `start_section`/`end_section`/`print_summary_block` (`lib/core/log.sh:87, 94, 106`) y `main` (`clean.sh:962-1009`) | 8 secciones | nombre de sección, «Nothing to tidy» implícito, `TOTAL_KB`, `TOTAL_ITEMS` | `➤ Nombre`, `✓ Nothing to tidy`, `Potential space: 80.6MB · 199 items` |

Emisor propuesto (fichero:línea, coste):

- Nuevo `lib/core/events.sh` (~25 líneas): `mole_event <tipo> k=v…` escribe una línea NDJSON en el fichero/fd de `MOLE_EVENTS_FILE` (vacío = no hace nada); `json_escape` hoy es local de `bin/uninstall.sh:175`, habría que subirlo a `lib/core/base.sh` (1 función movida). Se carga desde `lib/core/common.sh`.
- `bin/clean.sh`: +1 línea en `report_line` (51), `skip_line` (65) y `review_line` (72); +1 en `main` (≈`1005`) para el resumen (`TOTAL_KB`, `TOTAL_ITEMS`, `DRY_RUN`); `lib/core/log.sh`: +1 en `start_section` (87) y +1 en `end_section` (94) para delimitar secciones. **≈ 6 líneas tocadas + ~25 nuevas.**
- `needs_privileges` sin adivinar etiquetas: una variable global `EV_PRIV=1` fijada en `clean_system_sudo_items` (`clean.sh:766`) y `clean_apt_cache` (`849`) y emitida por las 5 llamadas de arriba (`753`, `792/795`, `814`, `821`, `870/873`): **≈ 4-6 líneas más** (o un 2.º argumento opcional en esos 6 sitios).
- Tests `bats` (patrón de `tests/clean.bats`): un caso por función + uno de dry-run completo: ≈ 60 líneas.
- Total orientativo: **≈ 100-130 líneas añadidas, ≈ 12 tocadas**, 0,5-1 día con tests.

### 9.2 `optimize` (`lib/optimize/tasks.sh`, `bin/optimize.sh`)

- `opt_line` (25), `opt_warn` (32), `opt_gray` (33), `opt_sub` (34), `opt_hint` (35): 36 + 22 + 35 + 17 + 15 = **125 llamadas** en `tasks.sh`, 5 funciones de 1 línea; un `mole_event line kind=<line|warn|gray|sub|hint> text=…` en cada una cubre todas sin tocar los sitios de llamada. `opt_outcome` (39): 78 llamadas, **1 función**: añadir `mole_event outcome task=$_OPT_CURRENT value=$1`.
- `bin/optimize.sh`: `run_task` (110), +1 línea (`task_start name`); `show_summary` (128-165), +1 línea con los seis contadores y `OPT_RECLAIMED_BYTES`; `Performance diagnosis` (84-106), 4 `echo` que pasarían por `opt_warn`/`opt_gray` o un `mole_event perf`.
- Total orientativo: **≈ 10 líneas tocadas + el `events.sh` compartido + ≈ 40 líneas de tests**, ≈ 0,5 día.

### 9.3 Parsear texto con `NO_COLOR=1` en Crewdeck

- `clean`: viable pero con pérdida: tamaños redondeados (no hay bytes), cuenta ausente cuando es 1, `needs_privileges` solo por coincidencia de etiquetas (las tres de C-16 más ` · skipped without sudo`), cualquier cambio de redacción de upstream rompe la regla (hay que añadirlo a la lista de vigilancia de R20). ≈ 150 líneas de Rust y un corpus de muestras por distro.
- `optimize`: **no es viable de forma fiable**. El resultado de cada tarea (`applied`/`unchanged`/`skipped`/`unavailable`/`attention`/`failed`, `opt_outcome`) **no se imprime**: solo el total al final (`9 unchanged | 4 unavailable`, `Would apply 1 optimization`). Para saber qué tarea cambiaría habría que inferirlo de la redacción de cada línea gris.
- Mantenimiento: el parche toca ~20 líneas en 5 ficheros y esas líneas casi no se mueven (el historial entero hasta `V0.8.0-linux`, 4 134 commits, toca `report_line…add_total` en 2 commits, `opt_line…opt_outcome` en 1 y `start_section…print_summary_block` en 1), así que el rebase tiene poco riesgo; el texto, en cambio, es lo que más se reformula entre versiones.
- Recomendación: coherente con D-05 cerrada («parche con emisor JSON en el fork»). No se implementó (la tarjeta no lo pide).

## 10. `mo update` y `mo remove` fuera de `~/.local/share/mole` (H-22, H-34 confirmados)

`docs/recon/mole-update-remove-inert.txt` (script `docs/recon/r2-scripts/update-inert.sh`). Contenedor `debian:bookworm` con `--network none`, usuario `u`, árbol de Mole copiado a `~/.local/share/crewdeck/mole-0.8.0` con enlace `current`, y `curl`, `wget`, `git`, `go` y `sudo` sustituidos por registradores delante en el `PATH`.

- **A. Máquina solo con Crewdeck** (sin `~/.local/share/mole`): `mo update`, `mo update --force`, `mo update --nightly`, `mo remove --dry-run`, `mo remove --yes` desde `current/mo`: todos salen 1 con el mensaje de rechazo (arriba), **0 intentos** de `curl/wget/git/go/sudo`, y el `diff` de todo `$HOME` (lista de ficheros con modo/tamaño + SHA256 de cada fichero, antes y después) está **vacío**, árbol de Crewdeck incluido.
- **B. Con un Mole oficial a la vez en `~/.local/share/mole`** (más enlaces `~/.local/bin/{mo,mole}`): `update`, `update --nightly`, `remove --yes` desde el árbol de Crewdeck: igual, 0 intentos, `diff` vacío; el Mole oficial no se toca.
- **C. Control** (el mismo comando desde el árbol instalado `~/.local/share/mole`): `mo remove --dry-run` lista `~/.local/bin/mo`, `~/.local/bin/mole`, `~/.local/share/mole` («Dry run, nothing removed») y `mo update` intenta la red (`curl -fsSL … https://api.github.com/repos/tw93/Mole/releases?per_page=100&page=1` registrado, `Could not reach GitHub`).
- Guardas: `bin/update.sh:42` (`mole_runs_installed_tree`, `lib/core/base.sh:171-177`, antes de cualquier ruta, incluida `--nightly`) y `bin/remove.sh:31-36` (`readlink -f $SCRIPT_DIR` ≠ `$MOLE_DATA_HOME/mole`). Sigue la salvedad de H-23: `~/.config/mole/` y `~/.local/state/mole/operations.log` son compartidos con un Mole oficial (aquí no se escriben con `MO_NO_OPLOG=1`).

## 11. Archivos y cómo reproducir

- `docs/recon/r2-scripts/`: `collect.sh` (muestras), `noescalation.sh`, `deps.sh`, `update-inert.sh`, `arch-real.sh`, `extras.sh`, `bats-debian.sh`, `bats-arch.sh`, `bats-red.sh`, `probe-nodesktop.sh`. Todos se ejecutan con `docker run --rm` (más `--platform linux/amd64` para Arch), montando `/dist` (los `.tar.gz` y `SHA256SUMS.txt`), `/src` (árbol con parche) y `/out`.
- `docs/recon/`: transcripciones (`no-escalation-*`, `mole-update-remove-inert`, `arch-real-run-labels`, `build-release-transcript`, `bats-red-unpatched`, `uninstall-list-no-desktop-packages`), `deps/`, `bats/`.
- Contenedores: todos con `--rm`; no queda ninguno de esta tarjeta (ver la entrega).
