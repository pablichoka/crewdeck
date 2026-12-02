# Mole para macOS: reconocimiento (R1)

Tarjeta `t_a114173f` · Mole `V1.75.0` (`main`) · commit `9c8d45cfa256df5fdce8c804e28b6b486bd6efaf` (coincide con P-01) ·
máquina: MacBook Pro Apple M4, macOS 26.6.2, `arm64` · fecha: 02-12-2026.

Clon de trabajo: `~/Developer/Mole`, rama local `crewdeck`. `HEAD` = `1f1ed804a7b794337898c2b4e385fd8b1670406b`
(un commit local sobre `9c8d45cf`: el parche P-18). Sin push, sin fork, nada instalado en el Mac.

## 0. Resumen

1. **Compila y se reubica.** `analyze-go` y `status-go` salen de `golang:1.26.10-bookworm` con `GOOS=darwin GOARCH=arm64`;
   `mole`, `mo`, `bin/` y `lib/` se copian a cualquier carpeta (también con espacios y detrás de un enlace `current`) y
   `status --json` funciona. Árbol mínimo en la sección 9.
2. **Sudo.** El `sudo` falso en el `PATH` **basta para que Crewdeck no escale** (de las 66 apariciones de `sudo` en `lib/` y `bin/`,
   64 lo resuelven por `PATH`; las dos con ruta absoluta solo se alcanzan siendo root, y Mole rechaza root). Con una sesión sudo simulada,
   `clean --dry-run` hace **57 llamadas a sudo** y añade una sección «System»; con el falso, 2 sondas y nada más.
   **Residuo:** en modo humano la TUI de `clean` sigue invitando a teclear una contraseña (que el falso descarta). Un parche
   `MOLE_NO_SUDO` de ≈25 líneas en 3 ficheros lo evita; recomendado como UX, no necesario para la garantía (sección 6).
3. **`mo update` (P-18).** Confirmado leyendo el código: actualiza el directorio desde el que se invoca `mole`. Parche
   `0001-no-self-update.patch` hecho y probado en Docker (sale con 1 y ningún registrador de `curl`/`sudo` se llama; sin
   marcador llega a la red). Sección 10.
4. **Discrepancias importantes con el plan** (sección 11): en macOS no existen `peripherals`, `top_apps` ni `restart_reason`;
   `mo uninstall --yes` **no existe** y el `uninstall` real exige terminal (C-03/`software --apply` no vale tal cual);
   `MOLE_TEST_NO_AUTH` existe en 41 puntos pero bloquea también la Papelera (no sirve en producción); `uninstall --list`
   da `size` como **texto** («3.39GB», «--»); `clean --dry-run` tarda 8–9 minutos aquí.

## 1. Compilación de los binarios Go (sin Go en el Mac)

`go.mod`: `go 1.26.0`, `toolchain go1.26.10`. Imagen: `golang:1.26.10-bookworm` (Go `go1.26.10 linux/arm64`, cross-compila).

```sh
docker run --rm -v ~/Developer/Mole:/src:ro -v "$PWD":/out -w /src \
  -e CGO_ENABLED=0 -e GOOS=darwin -e GOARCH=arm64 -e GOCACHE=/tmp/gocache -e GOPATH=/tmp/gopath \
  golang:1.26.10-bookworm sh -c 'go build -ldflags="-s -w" -o /out/analyze-go ./cmd/analyze \
                              && go build -ldflags="-s -w" -o /out/status-go  ./cmd/status'
```

(mismas banderas que `Makefile:21` y `release-arm64`, `Makefile:61-70`). Tiempo ≈ 40 s con la caché de módulos fría.

| Fichero | Tamaño | SHA256 (esta compilación) | Tipo |
|---|---|---|---|
| `bin/analyze-go` | 4 215 490 B | `9099f653cc0aba4cee795e1e00d78fd330d32d34b49c95fa384855a7c6cb9ad3` | Mach-O 64-bit arm64 |
| `bin/status-go` | 4 269 090 B | `62078944bc9ca89cf832b7fee007cf8aa7b2c9ed83a1bbe85b5d52ee6335ae12` | Mach-O 64-bit arm64 |

- **Nombres esperados:** `bin/analyze-go` y `bin/status-go` (`bin/analyze.sh:9`, `bin/status.sh:9`: `GO_BIN="$SCRIPT_DIR/…-go"`).
  Sin ellos, `mo status`/`mo analyze` salen con código 1 y el mensaje «Bundled status binary not found. Please reinstall Mole or
  run mo update to restore it.» (comprobado en el clon sin binarios). `install.sh:1350-1359` copia `bin/<n>-go` o
  `bin/<n>-darwin-<arch>` de la release a `<n>-go`.
- **Alternativa verificada:** los binarios de la release `V1.75.0` (`analyze-darwin-arm64`, `status-darwin-arm64`) descargados
  coinciden con su `SHA256SUMS` (`cd77afd3…41ebf` y `21107209…b056`). **No** coinciden bit a bit con los míos (la release se
  compila en un runner macOS con `make release-arm64`; Go estampa el estado de VCS): no es reproducible fuera de ese runner. Para
  R8 vale la compilación en Docker del plan; no hay discrepancia funcional (mismos flags y toolchain).
- Solo se probó `arm64`; `amd64` es el mismo comando con `GOARCH=amd64` (sin ejecutar: el Mac es `arm64`).

## 2. Reubicación (paso 3)

Dos copias de `mole`, `mo`, `bin/`, `lib/` más los dos binarios Go, ejecutadas con `cwd=/`:

| Árbol | `mo status --json` |
|---|---|
| `…/trees/treeA/` | código 0, JSON válido |
| `…/trees/Crewdeck.app/Contents/Resources/mole/` | código 0, JSON válido |
| `…/trees/current` (enlace simbólico al anterior) | código 0 |
| `…/trees/dir con espacios/current` → `mole-1.75.0/` | código 0 |

Cómo se resuelve la raíz: `mole:36-66` toma el directorio de `$0` si contiene `lib/core/common.sh` (si no, sigue enlaces
simbólicos) y fija `SCRIPT_DIR`; `mo:6-7` hace `exec "$SCRIPT_DIR/mole"`, así que `mo` y `mole` deben estar juntos. El árbol
no escribe nada dentro de sí mismo. Estado de usuario (fuera del árbol): `~/.config/mole/` (`clean-list.txt`, `whitelist`),
`~/.cache/mole/`, `~/Library/Logs/mole/` (no con `MO_NO_OPLOG=1`). Variables útiles: `MOLE_CONFIG_DIR`, `MO_NO_OPLOG`,
`NO_COLOR`.

**`install.sh --prefix` (solo dato, leído, no ejecutado).** `--prefix` solo fija `INSTALL_DIR` (por defecto `/usr/local/bin`,
`install.sh:159, 1161-1167`); el instalador copia `mole` y `mo` allí y `bin/`, `lib/` a `CONFIG_DIR` (`~/.config/mole`,
`install.sh:1527-1575`) y reescribe con `sed` la línea `SCRIPT_DIR=` de `mole` para fijarla (`:1611`). **No crea enlaces
simbólicos ni toca el `PATH`**: solo imprime «`<dir>` is not in your PATH» y la línea `export PATH=…` (`setup_path`, `:1664-1675`).
Si `INSTALL_DIR` no es escribible usa sudo (`needs_sudo`, `:1503-1515`). Coherente con C-05 retirada (el plan no lo usa).

## 3. Tabla subcomando × modo

Todas con `MO_NO_OPLOG=1`. «Sin TTY» = `</dev/null`, stdout/stderr a ficheros. «Con TTY» = `script -q /dev/null …`.
Códigos y tiempos medidos en este Mac (carga alta: Docker + otras tareas). `--json`/`--dry-run`: lo que existe en el código.

| Subcomando | `--json` | `--dry-run` | Sin TTY | Con TTY | Sudo (real / en `--dry-run`) |
|---|---|---|---|---|---|
| `status` | **Sí** (`cmd/status/main.go:25`); además NDJSON con `--watch`; sin TTY en stdout es JSON aunque no se pase `--json` (`shouldUseJSONOutput`, `cmd/status/main.go:36-47`, usado en `:399`) | n/a (solo lectura) | JSON, código 0, ≈9 s | el mismo JSON (con `--json`), 0 | ninguno |
| `analyze` | **Sí** (`cmd/analyze/main.go:22, 78`) | n/a | JSON, 0; `~/Downloads` ≈2 s; sin ruta ≈31 s | el mismo JSON, 0 | ninguno |
| `history` | **Sí** (`--json`, `--limit N`) | n/a | JSON, 0 (vacío con `MO_NO_OPLOG=1`) | JSON, 0 | ninguno |
| `uninstall --list` | **Automático**: JSON si stdout **no** es TTY (`bin/uninstall.sh:1985-1990`); con TTY, tabla de texto | n/a | JSON (array), 0, ≈26 s; `size` «--» en caché fría | tabla de texto con spinner, 0 | ninguno |
| `clean` | **No** | **Sí** | texto plano, 0, **≈8–9 min** (a 300 s se corta: código 142) | texto con spinners (79 KB), 0 | real: pasos de sistema; en `--dry-run`: 2 sondas (`sudo -n -v`, `sudo -n lsof -F pu -p 1`) |
| `optimize` | **No** | **Sí** | texto plano, 0, ≈10 s | texto con colores, 0 | real: 9 sitios (`lib/optimize/tasks.sh`); en `--dry-run`: **0 llamadas** |
| `installer` | **No** | **Sí** (`--dry-run`) | dibuja el menú una vez y sale con 0 (nada que seleccionar); ≈2 s | TUI interactiva: espera teclas (142 por `SIGALRM`) | ninguno (`bin/installer.sh` no tiene `sudo`) |
| `uninstall` (sin app) | **No** (solo `--list`) | **Sí** | solo el banner «DRY RUN MODE», 0 | selector interactivo: espera teclas (142) | real: apps con `needs_sudo` y casks; `--dry-run`: **0 llamadas** |
| `uninstall --dry-run <app>` | **No** | **Sí** | imprime el plan («Files to be removed», «Personal data kept») y 0 | muestra el plan y espera la confirmación (142) | `--dry-run`: **0 llamadas** |

Notas:
- **Con TTY, `mo` consulta GitHub.** `run_mole_command` (`lib/manage/update.sh:1030-1126`) llama a `check_for_updates` (`:1057`) cuando
  stdin, stdout y stderr son terminales y no hay `--json`/`--list`/`--help`: lanza una consulta en segundo plano y escribe
  `~/.cache/mole/{version_check,update_message}` (observado a las 09:27). Es lo que el parche de la sección 10 evita.
- **Sin TTY**, `mo` hace `exec` directo (`update.sh:1032-1034`): ni spinners ni consulta de red.
- `*.tty.exit` = 142 no es un fallo de Mole: la TUI espera teclas y vence el `alarm` de 300 s (o 60 s en las tandas
  `nosudo/` de `installer`/`uninstall`).
- Las cuatro `--dry-run` con `PATH=/tmp/nosudo:$PATH` dan el **mismo resultado** que sin él: ver sección 6.2.

## 4. Muestras

En `contracts/samples/macos/` (README propio con convención de nombres, notas sobre el pty y revisión de datos sensibles).
Los 9 comandos pedidos están con y sin TTY, más: `clean-dry-run-full.*` (con tope de 1800 s, porque a 300 s no termina),
`uninstall-list-warm.notty.*`, `uninstall-dry-run-app.*` (con `"icns creator"`), `nosudo/**` y `clean-list.head.txt`.

**Revisión de sensibles:** sin secretos (búsqueda de tokens, claves, contraseñas, correos y MAC: nada). Se **anonimizaron** los
nombres de `~/Downloads` en `analyze-json-downloads.*` (contenían nombres personales). Se conservan datos personales no secretos:
usuario en rutas, nombre de host, IP privada `192.168.68.53`, nombres de dispositivos Bluetooth, inventario de apps. Si el repo
es público (D-16), decide el usuario si quiere anonimizarlos.

Efectos de las ejecuciones en el Mac (permitidas por la tarjeta): `~/.config/mole/clean-list.txt` (lo escribe `clean --dry-run`),
`~/.cache/mole/*` (cachés de Mole y la consulta de actualización de los modos TTY). Nada en `~/Library/Logs/mole` (`MO_NO_OPLOG`).

## 5. Campos reales

### 5.1 `status --json` (macOS)

Claves de primer nivel (`cmd/status/metrics.go:62-95`): `collected_at`, `host`, `platform`, `uptime`, `uptime_seconds`, `procs`,
`hardware`, `health_score`, `health_score_msg`, `cpu`, `gpu[]`, `memory`, `disks[]`, `trash_size`, `trash_approx`, `disk_io`,
`network[]`, `network_history`, `proxy`, `batteries[]`, `thermal`, `sensors`, **`bluetooth[]`**, `top_processes[]`,
`process_collected_at`, `process_stale`, `zombie_count`, `zombie_parents[]`, `zombie_parents_complete`, `process_watch`,
`process_alerts[]`.

- **`peripherals`, `top_apps` y `restart_reason`: NO existen en macOS** (ni en la muestra ni en la estructura Go). H-15 vale para
  la rama `linux`; la nota de `SYNC.md` («periféricos solo en JSON») no se cumple en `V1.75.0`.
- **`hardware`** trae seis campos, todos texto: `model` («MacBook Pro»), `cpu_model` («Apple M4»), `total_ram` («24.0 GB»),
  `disk_size` («926.4 GB»), `os_version` («macOS 26.6.2») y **`refresh_rate`** («120Hz»; no está en H-15).
  **No son estables:** en una de las cuatro muestras salieron `model`, `cpu_model` y `refresh_rate` vacíos (`""`), `gpu` =
  `[{"name":"No GPU metrics available","note":"Install nvidia-smi or use platform-specific metrics"}]` y `bluetooth` =
  `[{"name":"No Bluetooth info"}]` (la lectura de `system_profiler` no llegó a tiempo). Confirma C-13: `hardware.*` como
  `Option<String>`, y tratar `""` como ausente.
- Otros detalles: `sensors` es `null` sin sensores; `network[].ip` puede ser `""`; `gpu[]` lleva `core_count` y `note`;
  `memory.pressure` es texto (`"warn"`); `thermal` mezcla enteros y decimales; `proxy.type`/`host` (p. ej. «TUN»/«utun0+»).
  El orden de `network[]` cambia entre ejecuciones.

### 5.2 `uninstall --list` (macOS)

Array de objetos con **seis** campos (`bin/uninstall.sh:2012`): `name`, `bundle_id`, `source` (`"App"` o `"Homebrew"`),
`uninstall_name`, `path` y `size`. **`size` es texto, no número**, en unidades decimales (base 1000, `bytes_to_human`,
`lib/core/base.sh:1062-1100`): «3.39GB», «27.0MB», «172KB», «4KB»; **«--»** cuando el tamaño aún no está en la caché (primera
ejecución: 54 de 57 apps; en la segunda ejecución sin TTY, ninguna); también «N/A» y «N/A (Steam-managed)»
(`uninstall_normalize_size_display`, `:57-71`). No trae `last_used`, `size_kb`, `kind` ni `needs_sudo`.
Para C-14: `size_bytes: Option<u64>` exige parsear «<número><B|KB|MB|GB>» (×1000) y dejar `None` para «--»/«N/A…»;
`needs_privileges` **no sale de `--list`** (el indicador `needs_sudo_flag` solo existe en el plan interno de
`lib/uninstall/batch.sh:2430`, no se exporta). `source` pasó de `"Homebrew"` (2 apps) a `"App"` (57) entre dos ejecuciones
(la detección de casks depende de `brew` y de la carga). JSON solo sin TTY en stdout; con TTY, tabla de texto.

### 5.3 Otros

- `analyze --json`: `scan_status`, `path`, `overview`, `entries[]{scan_status,name,path,size,is_dir,insight?,cleanable?,last_access?}`,
  `large_files[]{name,path,size}`, `total_size`, `total_files` (con ruta); sin ruta: `path:"/"`, `overview:true`,
  `scan_status:"partial"`, solo `entries[]` y `total_size`. Tamaños **numéricos** (bytes). H-16 vale.
- `history --json`: `logs{operations,deletions}`, `limit`, `sessions[]{command,run_id,attribution,started_at,ended_at,items,size,operation_count,failed_tasks}`,
  `deletions[]{timestamp,mode,status,size_kb,path}` (`lib/core/history.sh:871-958`). Vacío en las muestras por `MO_NO_OPLOG=1`:
  los resultados de una ejecución real solo se podrían leer de aquí si **no** se desactiva el registro.

## 6. Auditoría de sudo

### 6.1 Inventario (`lib/` y `bin/`)

Buscadas todas las apariciones de `sudo` como comando (sin comentarios ni textos): **66 en 13 ficheros** + **28 usos indirectos**
de `_mole_bounded_sudo`/`_mole_bounded_sudo_until` (`lib/core/file_ops.sh:53-85`, `:2071-2325`, `:3678-4122`;
`lib/clean/apps.sh`, `lib/clean/system.sh`), que resuelve el binario con `command -v sudo` (`file_ops.sh:70`) y por tanto
respeta el `PATH`. Lista cruda: `docs/recon/mole-macos-assets/sudo-sites.tsv`. No hay `osascript … with administrator privileges`,
`authopen`, `pkexec` ni `doas`.

| Dónde (fichero:línea) | Qué es | Ruta | Si `sudo` falla |
|---|---|---|---|
| `lib/core/sudo.sh:129, 213, 308, 331`; `:273` | **sondas** `sudo -n true` / `sudo -n -v` (y el *keepalive* cada 2–30 s) | relativa | `has_sudo_session`/`adopt_sudo_session` devuelven 1 → `MOLE_SUDO_ESTABLISHED=false`; `clean` pone `SYSTEM_CLEAN=false` y dice «System caches need sudo…» (`bin/clean.sh:1711-1740`) |
| `lib/core/sudo.sh:113, 212` | **autenticación real** `sudo -v` con la TTY (contraseña o Touch ID) | relativa | `request_sudo_access` devuelve 1 («Authentication failed, continuing with user-level cleanup», `bin/clean.sh:575-600`) |
| `lib/core/sudo.sh:166, 236` | **contraseña por tubería** `printf "$password" \| sudo -S -p "" -v` (la usa la TUI de `clean` con lo que el usuario teclea, `bin/clean.sh:586-601`) | relativa | igual; con el falso la contraseña tecleada se descarta |
| `lib/core/sudo.sh:103, 147, 176, 234` | `sudo -k` (invalidar caché) | relativa | sin efecto |
| `lib/core/log.sh:500` | sonda en el log de depuración | relativa | solo imprime «Sudo Access: Required» |
| `lib/core/app_protection.sh:2968` / `:2973` | sonda / **uso real** `sudo pkill -9 -x <proceso>` (solo si la sonda pasó) | relativa | se omite el `pkill` y sigue con los reintentos sin privilegios |
| `lib/core/file_ops.sh:743-775` | sonda `sudo -n lsof -F pu -p 1` y uso `sudo -n lsof` | relativa | `_MOLE_COMPLETE_LSOF_MODE=unknown` → «no se puede asegurar que no esté abierto» → se **conserva** el elemento |
| `lib/core/file_ops.sh:2017`, `:2562` | `sudo -n rm` (symlink), `sudo -n du -skP` | relativa | `rm` devuelve fallo y se registra `FAILED`; `du` da tamaño desconocido |
| `lib/core/file_ops.sh:3038-3316` | Papelera privilegiada (`/Library/…`): `mkdir/chown/chmod/mktemp/mv/rmdir` con `sudo -n` | relativa y rutas absolutas **de los comandos** (`/bin/mkdir`…) | `return 1` → no se mueve a la Papelera |
| `lib/core/file_ops.sh` vía `_mole_bounded_sudo` (≈20 sitios: `:2071-2325`, `:3678`, `:3792-3857`, `:4020-4122`) | `sudo -n test/stat/du/rm/find/plutil` sobre rutas de sistema | relativa | cada paso devuelve error y se omite |
| `lib/clean/apps.sh:1427, 1577, 1624, 1733, 1746, 1814, 2329, 2357`; `lib/clean/system.sh:93, 615`; `lib/clean/dev.sh:2747` | sondas/lecturas/borrados de la sección «System» y servicios huérfanos (solo con `SYSTEM_CLEAN=true`; `system.sh:93` es el `sudo -n stat` del `powerlog`, visto en la ejecución con sesión simulada) | relativa | se omite la sección («skipped, sudo denied», dev.sh:1905, 2349) |
| `lib/optimize/tasks.sh:191, 193, 202` | **uso real** `sudo dscacheutil -flushcache`, `sudo launchctl kill`, `sudo -u _mdnsresponder killall` | relativa | la tarea devuelve fallo/«skipped» |
| `lib/optimize/tasks.sh:792, 796, 856, 958, 1348` | **uso real** `sudo route -n flush`, `sudo arp -a -d`, `sudo diskutil resetUserPermissions`, `sudo mdutil -E /`, `sudo periodic …` | relativa | solo si `optimize_sudo_available`; si no, «skipped (admin access required)» (outcome `skipped`) |
| `lib/optimize/tasks.sh:1943, 1952` | sonda + `sudo -n sfltool dumpbtm` (lectura) | relativa | se omite el *fallback* |
| `lib/uninstall/batch.sh:471`; `lib/uninstall/brew.sh:568` | `sudo launchctl unload` (app con `needs_sudo`); `sudo -u $SUDO_USER env …` (solo root) | relativa | descarga fallida, el desinstalado sigue/avisa |
| `lib/uninstall/batch.sh:2596-2610` | `ensure_sudo_session` antes de desinstalar apps con admin o casks; **no en `--dry-run`** (`${MOLE_DRY_RUN:-0} != 1`) | — | `log_error "Admin access denied"` y vuelve 1 (nada se desinstala) |
| `lib/manage/update.sh:171, 207` | `sudo -n "$@"` (bloqueo de actualización), `/bin/sh -c 'sudo -n true'` | relativa | solo en `mo update` (bloqueado por P-18) |
| `lib/manage/remove.sh:411` | `sudo rm -f` del lanzador | relativa | `mo remove` (no expuesto) |
| `bin/touchid.sh:36, 144-147, 190, 274` | **escribe `/etc/pam.d/sudo_local`** | relativa | `mo touchid` (no expuesto) |
| **`bin/clean.sh:102`, `lib/clean/brew.sh:168`** | `/usr/bin/sudo -u "$SUDO_USER" -- …` | **ABSOLUTA** (únicas dos) | **inalcanzables**: se usan solo con `EUID=0` (ver abajo) |

**Rutas absolutas:** solo esas dos, ambas de «ejecutar como el usuario invocante cuando el proceso es root». Mole sale si
`EUID=0` en `mole:10`, `bin/clean.sh:10`, `bin/uninstall.sh:10`, `bin/optimize.sh:10`, `bin/installer.sh:9`, etc.; con P-10 Crewdeck también.
El falso del `PATH` no las intercepta, pero no se pueden alcanzar.

**Ruta `osascript` de contraseña:** `request_sudo_access` (`sudo.sh:137-163`) tiene un diálogo gráfico `display dialog … with hidden
answer` que se activa si `/dev/tty` no es legible/escribible. Probado sin terminal de control (`setsid`) con `osascript` y `sudo`
sustituidos por registradores: **no se llamó a `osascript`** (en macOS `/dev/tty` figura como legible aunque no haya terminal,
así que `is_gui_mode` no se activa) y las llamadas al `sudo` falso fueron `-n true` ×3 y `-k` ×2. Código muerto en la práctica;
el falso lo neutralizaría igualmente (el diálogo recogería una contraseña que iría al falso).

### 6.2 Ejecución con el `sudo` falso (`/tmp/nosudo/sudo`: `echo "crewdeck: sudo bloqueado" >&2; exit 1`)

Las cuatro `--dry-run` repetidas con `PATH=/tmp/nosudo:$PATH` (`contracts/samples/macos/nosudo/**`, sin TTY y con TTY):

| Comando | Códigos (sin/con falso) | Diferencias de salida |
|---|---|---|
| `clean --dry-run` | 0 / 0 (ambos con tope 1800 s) | solo cifras vivas: total 18.70 GB → 18.67 GB; «Antigravity» se omite o no según esté abierta la app. Mismo texto de sudo («System caches need sudo, run sudo -v && mo clean --dry-run…») |
| `optimize --dry-run` | 0 / 0 | solo estado vivo (memoria, **VPN activa** que cambia «DNS cache refreshed» por «skipped, active VPN detected») |
| `installer --dry-run` | 0 / 0 | idéntica |
| `uninstall --dry-run [app]` | 0 / 0 | idéntica salvo «Leftovers kept (scan timed out)» bajo carga |

Con un `sudo` falso **que registra** cada llamada (`/tmp/nosudo-log/sudo`, mismo comportamiento: sale 1) en las cuatro:
`clean`: **2 llamadas** (`sudo -n -v`, `sudo -n lsof -F pu -p 1`); `optimize`, `installer`, `uninstall`, `uninstall <app>`: **0**.
No apareció ningún prompt de sudo en ninguna ejecución (en este Mac no hay ticket de sudo activo: `sudo -n true` → «a password is required»).

**Qué evita el `PATH` (sesión sudo activa simulada).** No se puede abrir una sesión real (no se teclean contraseñas), así que se
usó un `sudo` de auditoría que **sale 0 sin ejecutar nada** y anota (`/tmp/sudo-permissive/sudo`), equivalente a «NOPASSWD o ticket
reciente». `clean --dry-run` con él: imprime «✓ Admin access available, system preview included», añade la sección «➤ System» y
hace **57 llamadas** (18 `sudo -n -v` del *keepalive*, 11 `sudo -n true`, 20 `sudo -n test -d/-L` sobre `/Library/…` y
`/private/var/…`, 5 `sudo -n find` en `/private/var/folders`, 1 `lsof`, 1 `stat` del `powerlog`). `optimize --dry-run` y
`uninstall --dry-run <app>` siguen en **0**. Es decir: con una sesión abierta, `clean --dry-run` escala **en silencio** (P-08).
Con el falso delante, 2 sondas y la sección de sistema no se genera.

### 6.3 Recomendación

1. **El `PATH` basta para la garantía de U-02** (nunca escalar): todos los usos reales de `sudo` pasan por `PATH`; los dos
   absolutos requieren `EUID=0`, que Mole y P-10 rechazan; no hay `osascript`/`authopen` de privilegios; `sudo` falla siempre con 1
   y Mole falla cerrado en cada sitio (omitir, conservar, «skipped»). Medido: 2 sondas en `clean --dry-run`, 0 en el resto.
2. **No usar `MOLE_TEST_NO_AUTH=1` como bloqueo.** El gancho existe (41 líneas de código en 12 ficheros de `lib/` y `bin/`, más 5 en `install.sh`: no solo en `ensure_sudo_session` como decía H-25) y deja `sudo` en 0 llamadas, pero **también devuelve error en
   cada movimiento a la Papelera** (`file_ops.sh:2955-2958`, `:3088-3090`, `:3468-3470`), fuerza el color y cambia rutas de
   test (`mole_test_path_override`). Con él, `clean`/`uninstall` reales no borrarían nada.
3. **Parche `MOLE_NO_SUDO` en `main` (opcional, recomendado para el modo humano; D-13):** el falso no cambia lo que la TUI **muestra**:
   `prompt_for_system_clean` (`bin/clean.sh:550-614`) pregunta «System caches need sudo. Enter continue, Space skip» y, si el
   usuario teclea, **lee una contraseña** (`read_clean_sudo_password_remainder`, `:537-548`) y la pasa a `sudo -S` (descartada por el
   falso, pero Crewdeck habría invitado a teclearla). `request_sudo_access` también imprime «Enter your credentials:».
   Tamaño estimado: **≈25 líneas en 3 ficheros**: (a) `lib/core/sudo.sh`: `[[ "${MOLE_NO_SUDO:-}" == 1 ]] && return 1` al principio de
   `has_sudo_session` (`:303`), `adopt_sudo_session` (`:311`), `request_sudo_access` (`:120`), `request_sudo_access_with_password`
   (`:220`), `ensure_sudo_session` (`:365`) y `ensure_sudo_session_with_password` (`:397`) = 6 guardas de 1–3 líneas, junto a las guardas de
   test que ya tienen; (b) `bin/clean.sh`: en `prompt_for_system_clean` (`:550`) `[[ MOLE_NO_SUDO ]] && { SYSTEM_CLEAN=false; return 0; }`
   (2 líneas); (c) `lib/core/file_ops.sh:_mole_bounded_sudo` (`:57`): `return 1` (1–2 líneas) como red de seguridad. Más 1–2 casos en
   `tests/manage_sudo.bats`. Riesgo bajo; **no cambia el comportamiento sin la variable**. Decisión del usuario (UX en modo humano);
   no bloquea nada de la fase A.

## 7. D-05 macOS: salida JSON para `clean`, `optimize`, `installer` y `uninstall`

Estado: ninguno tiene `--json` (`clean`: `bin/clean.sh:2309-2345`; `optimize`: `bin/optimize.sh:208-240`; `installer`:
`bin/installer.sh:995-1016`; `uninstall`: `bin/uninstall.sh:2093-2150`, solo `--list`). Todos imprimen texto con iconos Unicode y
colores. Los datos estructurados **ya existen en memoria** en tres de los cuatro:

### `clean` (el más rentable)
- **Libro de candidatos (*ledger*)**: cada candidato se anota con un registro NUL-delimitado `identity, size_kb, items, size_known,
  section, path` en `append_dry_run_cleanup_target` (`bin/clean.sh:202-237`); los ≈35 llamadores de `lib/clean/*.sh` (`record_dry_run_cleanup_target`,
  `bin/clean.sh:238-284`) pasan todos por ahí. `emit_deduplicated_dry_run_ledger` (`:301-438`, con un script Perl) añade `covered_by`, y
  **`render_clean_preview_from_ledger` (`:455-516`) es el único consumidor**: escribe `~/.config/mole/clean-list.txt` y calcula los totales
  (`total_size_cleaned`, `files_cleaned`, `total_items`, `DRY_RUN_TOTAL_PARTIAL`, `:507-513`; el resumen sale en `:2133-2266`).
- **Dónde:** (1) `--json` en `main` (`:2319`, implica `--dry-run`); (2) `exec 3>&1 1>&2` al arrancar para que todo el texto humano vaya a
  stderr y el JSON salga por el descriptor 3; (3) en `render_clean_preview_from_ledger`, junto al `echo … >> $EXPORT_LIST_FILE`, emitir
  `{section, path, size_bytes, items, size_known, covered_by}` y al final `{total_bytes, items, partial, skipped[]}`; (4) opcional: el nombre de
  la regla (p. ej. «User app cache») solo se conoce en `_safe_clean_impl` (`:910-1578`, argumento de descripción): exportar `CURRENT_RULE` y
  añadirlo como 7.º campo del registro (`:202-237`, `:301-438`, `:455-516`). Reutilizar `history_json_escape` (`lib/core/history.sh:689`) o
  `json_escape` (`lib/check/health_json.sh:103`).
- **Coste:** ≈**70–90 líneas en un solo fichero** (`bin/clean.sh`) + 1 `tests/clean_json.bats` (≈40). El riesgo está en el script Perl de
  deduplicación (formato NUL de 7 campos). La ejecución **real** (`--apply`) no tiene libro: el detalle por fichero sale de `mole_delete`/`_mole_delete_log`
  (`file_ops.sh:2673`) y del registro `mo history --json` (con el registro **activado**).
- **Alternativa de texto:** `~/.config/mole/clean-list.txt` es estable (`=== Sección ===` y `ruta  # 4.49GB[, N items][, counted under …]`) pero con
  tamaños redondeados («4.49GB»), lo escribe en un fichero compartido con un Mole oficial instalado aparte, y la salida por consola no tiene
  estructura (rótulos como «User app cache · 74 items, 4.49GB dry»). Sirve de parche provisional, no de contrato.

### `optimize`
- Ya hay **catálogo y resultados canónicos**: `lib/optimize/catalog.sh:11-88` (acción, manejador, nombre, descripción, `safe`) y
  `lib/optimize/outcomes.sh:106-136` (`optimize_task_finish` guarda `MOLE_OPTIMIZE_RESULT_ACTIONS[]`/`_OUTCOMES[]` con seis valores: `applied`,
  `unchanged`, `skipped`, `unavailable`, `attention`, `failed`). El bucle está en `bin/optimize.sh:318-332`; el resumen en
  `bin/optimize.sh:55-117`.
- **Dónde:** `--json` en `main` (`:222`); tras el bucle (`:332`) imprimir
  `{action, health_name, description, outcome}` por tarea y los contadores (`optimize_outcome_count`, `outcomes.sh:138-160`).
  Para el texto de detalle de cada tarea: `opt_msg` (`lib/optimize/tasks.sh:20-27`) es el único punto de salida de 68 sitios (más 76 `echo -e`
  sueltos en el mismo fichero): acumular en un array por acción si se quiere `detail`.
- **Coste:** ≈**40–50 líneas** en `bin/optimize.sh` (+≈12 en `tasks.sh` solo para `detail`). Riesgo bajo.
- **Alternativa de texto:** cada tarea imprime `➤ <health_name>` y líneas `○`/`◎`/`-` de resultado; los nombres de tarea son estables pero
  el resultado por tarea no se puede distinguir de forma fiable (los iconos no se corresponden 1:1 con los seis outcomes).

### `installer`
- Datos en tres arrays paralelos `INSTALLER_PATHS`, `INSTALLER_SIZES`, `INSTALLER_SOURCES` (`bin/installer.sh:218-220`, publicados en `:420-422`
  al final de `collect_installers`, `:308-427`). **No hay camino sin TTY**: `perform_installers` (`:878`) entra siempre en el menú interactivo
  (`show_installer_menu`, `:656`); sin TTY dibuja una vez y sale con 0 (muestra `installer-dry-run.notty.stdout`).
- **Dónde:** `--json`/`--list` en `main` (`:1005`): tras `collect_installers` imprimir los tres arrays como `[{path,size_bytes,source}]` y salir;
  para el borrado real, un `--yes` que salte `show_installer_menu` y use todos o una lista.
- **Coste:** ≈**30–40 líneas** (solo escaneo) o ≈60 con borrado no interactivo. Riesgo bajo.
- **Alternativa de texto:** el dibujo del menú con códigos de cursor (`\r`, ANSI): no recomendable.

### `uninstall`
- `--list` ya da JSON (sección 5.2). El plan de desinstalación está en `app_details[]` (campos `app_name|app_path|bundle_id|total_kb|encoded_files|
  encoded_system_files|has_sensitive_data|needs_sudo_flag|is_brew_cask|cask_name|…`, `lib/uninstall/batch.sh:2430`), que `_batch_preview_and_confirm`
  (`:2418-2610`) pinta y `_batch_execute_removals` (`:2628`) / `_batch_render_summary` (`:3231`) ejecutan y resumen.
- **Dónde:** `--json` en `bin/uninstall.sh:2117` (junto a `--dry-run`); emitir en `_batch_preview_and_confirm` `{name,bundle_id,path,size_kb,needs_sudo,
  is_brew_cask,files[],personal_data_kept[]}` y, al terminar, `{removed[],failed[]}` en `_batch_render_summary`.
- **Coste:** ≈**60–80 líneas** en `lib/uninstall/batch.sh` + flag en `bin/uninstall.sh`. Más delicado (campos codificados, rutas con espacios).
- **Bloqueo previo para `software --apply`:** `mo uninstall --yes` **no existe** (sección 11) y el borrado real exige terminal
  (`lib/uninstall/batch.sh:2531-2540`, devuelve 3). Hace falta además ≈**15 líneas** para un `--yes`/`--no-confirm` que se salte la lectura
  de la tecla de `:2543-2575` (con las mismas protecciones: sin TTY solo con la bandera explícita).
- **Alternativa de texto:** «Files to be removed:» y «Personal data kept:» + rutas con prefijo de icono; `--dry-run <app>` sin TTY sí funciona,
  pero el formato no es contrato.

### Recomendación
Con D-05 ya cerrada («parche con emisor JSON en el fork»): **`clean` y `optimize` primero** (≈110–140 líneas en total; los datos ya están
estructurados y es lo que pide la v1: vista previa y resultado), con los dos como un único parche `0002-json-emitters.patch` y pruebas Bats.
`installer` y `uninstall` después, solo si se quiere `software --apply`/limpieza de instaladores desde la app; mientras tanto,
`software --json` se cubre con `uninstall --list` (sección 5.2) y `installer` no entra. Parsear texto solo como puente: es frágil
(iconos, localización de tamaños, cambios por versión y la lista de vigilancia de R20). Coste global de los cuatro ≈**230–290 líneas** más
pruebas; cada actualización de Mole obliga a reaplicar 2–4 parches más (P-13).

## 8. `mo update` en macOS (H-36, P-18): lectura del código

- `mole:370-397`: `mo update [--force] [--nightly]` → `update_mole`. Menú interactivo (`mole:315-322`): tecla «UPDATE» solo si hay aviso en
  caché. `mole` sin argumentos (`mole:430-437`) llama a `check_for_updates`.
Números de línea del `V1.75.0` **sin parchear** (el parche los desplaza +16/+20 más abajo):

- `update_mole` (`lib/manage/update.sh:1240`, **`update_mole() (`: cuerpo en subshell**, así que `exit 1` devuelve 1 al llamador y con `set -e`
  corta `mole`). Solo se desvía para Nix (`:1259-1265`) y Homebrew (`:1266-1280`).
  Después: `mole_path=$(resolve_mole_source_path)` (`:1282`; la función en `:711-725` usa `MOLE_ENTRY_SCRIPT`, fijado en `mole:72` con el `$0` invocado),
  `install_dir="$(cd "$(dirname "$mole_path")" && pwd)"` (`:1287`), descarga `https://raw.githubusercontent.com/tw93/mole/<ref>/install.sh`
  (`:1393`, con `curl` o `wget`) y lo ejecuta con **`--prefix "$install_dir" --config "$config_dir"`** (`_run_staged_installer`, `:1539`;
  `config_dir=${MOLE_CONFIG_DIR:-$SCRIPT_DIR}`; el camino de reparación, `:496` y `:508`, hace lo mismo con `bash -s`).
  Es decir: **sobrescribe el árbol desde el que se invocó `mole`** (`mole` y `mo` en `install_dir`; `bin/`, `lib/` y los binarios Go en `config_dir`),
  con el Mole oficial sin parches. Usa sudo solo si `install_dir` no es escribible (`update_install_requires_sudo`, `:181`; `request_sudo_access`, `:1445`).
- `check_for_updates` (`:975-1028`): consulta GitHub en segundo plano (caché `~/.cache/mole`, 1 h si falla y 24 h si va bien) y escribe el
  aviso «Update X available, run mo update».
- La guarda `mole_runs_installed_tree` de H-22 **no existe** en `main`.

## 9. Árbol mínimo del paquete macOS (H-37)

**Basta con `mole`, `mo`, `bin/`, `lib/` más `bin/analyze-go` y `bin/status-go`** (60 ficheros, 11 MB; los dos binarios Go son 8,3 MB).
Probado con el árbol completo reubicado (sección 2) y con un árbol recortado (47 ficheros: `mole`, `mo`, `bin/{status,analyze,clean,uninstall}.sh`
+ los dos `*-go`, `lib/core/`, `lib/clean/`, `lib/uninstall/`, `lib/ui/`, `lib/manage/{update,remove,whitelist}.sh` y `lib/optimize/catalog.sh`)
que ejecutó `status --json`, `analyze --json ~/Downloads`, `uninstall --list` y `clean --dry-run` (completo) con código 0
(una primera pasada de `clean` se canceló por un timeout interno de sección, «clean_browsers timed out (exit 124)», mientras corrían otras
tres tareas pesadas; repetida a solas terminó con 0).

**Ablación** (quitar un componente del árbol completo reubicado y repetir los cuatro comandos; guion `ablation.sh`; «falla» = salida distinta de la esperada):

| Se quita | `status --json` | `analyze --json ~/Downloads` | `uninstall --list` | `clean --dry-run` (arranque, 45 s) |
|---|---|---|---|---|
| nada (completo, 60 ficheros) | OK | OK | OK | OK |
| `lib/clean/` | OK | OK | OK | **falla** (código 1) |
| `lib/uninstall/` | OK | OK | **falla: código 0 y stdout vacío** | OK |
| `lib/ui/` | OK | OK | **falla: código 0 y stdout vacío** | OK |
| `lib/manage/update.sh` o `lib/manage/remove.sh` | **falla** | **falla** | **falla** | **falla** (las cuatro con código 0 y stdout vacío: `mole:131-132` los carga siempre) |
| `bin/status.sh` / `bin/status-go` | **falla** (1) | OK | OK | OK |
| `bin/analyze.sh` / `bin/analyze-go` | OK | **falla** (1) | OK | OK |
| `bin/uninstall.sh` | OK | OK | **falla** (1) | OK |
| `bin/clean.sh` | OK | OK | OK | **falla** (1) |
| `mo` | falla (2) | falla (2) | falla (2) | falla (2) |
| `lib/optimize/`, `lib/check/`, `lib/manage/whitelist.sh`, `lib/manage/purge_paths.sh`, `bin/{optimize,installer,purge,slim,touchid,completion,history}.sh` | OK | OK | OK | OK |

Consecuencias: (1) el mínimo estricto para los cuatro comandos es `mole`, `mo`, `bin/{status,analyze,clean,uninstall}.sh`, `bin/{status,analyze}-go`,
`lib/core/`, `lib/clean/`, `lib/uninstall/`, `lib/ui/` y `lib/manage/{update,remove}.sh`; (2) **un fichero de `lib/` ausente puede dar
código 0 con la salida vacía** (el mensaje `No such file or directory` solo sale por stderr): la prueba de humo de `crewdeck core update` debe validar
la salida, no solo el código; (3) como el plan soporta también `optimize` (C-15) y D-12 no recorta nada, **recomendación para R8: empaquetar el árbol
completo** (`mole`, `mo`, `bin/`, `lib/` más los dos `*-go`, más `.crewdeck-manifest.json`): son 11 MB y no hay ahorro que justifique trocear.

Reglas del árbol: `mole`, `mo`, `bin/*.sh` y `bin/*-go` con bit de ejecución; `mo` junto a `mole`; `lib/manage/update.sh` y `remove.sh`
son obligatorios aunque no se usen (`mole:131-132` los carga siempre); `lib/optimize/catalog.sh` lo carga `lib/manage/whitelist.sh`.
Dependencias del sistema que usa Mole en estos comandos: `/usr/bin/perl` (`run_mole_command` y el libro de `clean`), `bc` (solo `optimize`),
`plutil`, `mdls`, `system_profiler`, `lsof`, `osascript`; todas vienen con macOS. No hace falta `curl` salvo para `update`.
Sin `bin/status-go`/`bin/analyze-go`, `status` y `analyze` salen con 1 y el mensaje de la sección 1.
El marcador de P-18 (`.crewdeck-manifest.json`) va en la raíz del árbol, junto a `mole`.

## 10. P-18: guarda contra `mo update`

Parche: `vendor/patches/macos/0001-no-self-update.patch` (`git format-patch -1` de la rama `crewdeck`, commit `1f1ed804`):
`lib/manage/update.sh`, +21 líneas, 3 trozos.

1. Función `mole_is_crewdeck_managed` (tras `resolve_mole_source_path`): verdadera si existe `.crewdeck-manifest.json` en el directorio del `mole`
   invocado (`MOLE_ENTRY_SCRIPT`, que es el que reescribe `update_mole`) **o** en `SCRIPT_DIR` (donde vive `lib/`); en un árbol de Crewdeck son el mismo.
2. `update_mole`: primera sentencia (antes de los `trap` y de las comprobaciones de Nix/Homebrew, es decir, antes de cualquier red o escritura):
   `log_error "Managed by Crewdeck: use crewdeck core update"; exit 1`.
3. `check_for_updates`: `mole_is_crewdeck_managed && return 0` (sin consulta de red y sin escribir `~/.cache/mole/{version_check,update_message}`);
   cubre el menú (`mole:435`) y el aviso de `run_mole_command` (modos con TTY).

Prueba en Docker `debian:bookworm` (`--net none`, usuario 1000, `curl`/`wget`/`git`/`sudo` sustituidos por registradores que anotan la llamada y salen con 7;
guion `docs/recon/mole-macos-assets/p18-test.sh`, transcripción completa `docs/recon/mole-macos-p18-docker-transcript.txt`):

| Caso | Resultado | `curl` / `git` / `sudo` |
|---|---|---|
| A. `update_mole`, árbol parcheado, **con** marcador | «Managed by Crewdeck: use crewdeck core update», **rc=1** | **0 / 0 / 0** |
| B. `update_mole`, parcheado, sin marcador | llega a la red («Checking for updates», «Unable to check for updates») rc=1 | **6 / 3 / 0** |
| C. `check_for_updates`, con marcador | rc=0, sin `version_check` | **0 / 0 / 0** |
| D. `check_for_updates`, sin marcador | rc=0, crea `version_check` | 2 / 0 / 0 |
| E. **Control** `V1.75.0` sin parche, **con** fichero marcador | llega a la red | 6 / 3 / 0 |
| F. Control sin parche, con marcador, `check_for_updates` | consulta | 2 / 0 / 0 |
| G. Entrypoint real `mole update`: parcheado con marcador / parcheado sin marcador / sin parche con marcador | rc=1 sin llamadas / rc=1 llega a la red / rc=1 llega a la red | `curl` 0 / 6 / 6; `sudo` 0 en las tres |
| H. `mole --version` con marcador | «Mole version 1.75.0» (no se rompe) | — |

En el Mac **no se ejecutó `mo update`**. Nota: sin red (`--net none`) ni los casos B/E llegan a instalar nada; lo que demuestra la prueba es que la guarda corta
**antes** de la primera llamada de red, y el control E/F que el fichero marcador por sí solo no frena nada en el `V1.75.0` oficial.
Fuera de P-18 (no incluido): `mo remove` (`lib/manage/remove.sh:149-430`) también reconoce árboles «manual installs» y borra el lanzador y
`~/.config/mole`, pero exige terminal interactiva y Crewdeck no lo expone; si se quiere cerrar, la misma condición al principio de `remove_mole` (≈4 líneas).

## 11. Discrepancias del plan con la realidad

| Id del plan | Lo que dice | Realidad en `V1.75.0` (macOS) |
|---|---|---|
| H-15 (y `SYNC.md`) | `status --json` trae `peripherals`, `top_apps`, `restart_reason`; el JSON de periféricos también en Mac | **No existen** en macOS. Hay `bluetooth[]`, `hardware.refresh_rate`, `zombie_*`, `process_*`. `hardware.model/cpu_model/refresh_rate` pueden venir `""` en algunas lecturas |
| C-13 | `hardware` con cinco campos `Option<String>` | Seis (falta `refresh_rate`); confirmado `Option` por la lectura vacía |
| H-17 / C-14 | macOS `size` «según la muestra de R1» | **Texto** decimal («3.39GB»), «--» en frío, «N/A…»; sin `last_used`, `size_kb` ni `needs_sudo` en `--list` |
| H-18 / C-03 (v2) | `software --apply` con `mo uninstall --yes <nombre>` sin TTY | **`--yes` no existe en macOS** (`bin/uninstall.sh:2113-2150` rechaza opciones desconocidas) y el borrado real **exige terminal** (`lib/uninstall/batch.sh:2531-2540`, código 3). Dry-run sin TTY: imprime el plan y sale con 0. `installer` real también exige TTY |
| H-25 | «gancho `MOLE_TEST_NO_AUTH` solo en `ensure_sudo_session`»; «14 sondas en 27 ficheros» | Gancho en **41 líneas de código de 12 ficheros** de `lib/` y `bin/` (más 5 en `install.sh`); y **bloquea la Papelera** (no es un bloqueo de sudo reutilizable). `sudo`: 66 apariciones en 13 ficheros de `lib/` y `bin/` + 28 indirectas por `_mole_bounded_sudo` |
| P-08 | macOS solo con el `PATH` mientras R1 no recomiende parche | Basta para no escalar (medido); parche `MOLE_NO_SUDO` (≈25 líneas) solo por la TUI de contraseña de `clean` (D-13 en modo humano) |
| H-36 | `update_mole` actualiza el directorio invocado | Confirmado; además es función-subshell, y los modos con TTY llaman a `check_for_updates` (red + caché). La guarda va antes de Nix/Homebrew |
| H-37 | `bin/analyze.sh:9` busca `bin/analyze-go`; `install.sh:1389-1390` | Confirmado (`bin/status.sh:9` igual). Líneas de `install.sh` reales: `1350-1359` (copia) y `1311-1317` (`go build` si hay Go) |
| P-04 | `clean`/`optimize` 600 s | `clean --dry-run` tardó **500–534 s** con carga (3 a la vez) y ≈8 min solo; cortado a 300 s (142) y con timeouts internos de sección bajo carga («clean_browsers timed out (exit 124)»). 600 s queda justo en un Mac con muchos proyectos de Dart/Android |
| P-03 | `analyze` sin ruta analiza `$HOME` | Sin ruta: `path:"/"`, `overview:true`, `scan_status:"partial"`, entradas «insight» (Docker, Spotify, Homebrew…) que cuelgan de `~/Library`; ≈33 s. `$HOME` explícito sigue siendo lo correcto |
| (nuevo) | — | Con TTY, `mo` consulta GitHub y escribe `~/.cache/mole` (sin P-18 `check_for_updates`) |
| (nuevo) | — | `clean --dry-run` escribe `~/.config/mole/clean-list.txt` en el home real aunque se ejecute desde otro árbol |
| (nuevo) | — | Salidas **no deterministas** (totales, VPN, apps abiertas): las pruebas de mapeo deben usar muestras fijas, no regenerar en cada CI |

## 12. Límites

- Una sola máquina (Apple M4, macOS 26.6.2, `arm64`); `amd64` y otras versiones de macOS sin probar. De las dos muestras guardadas de `status`,
  la sin TTY trae `hardware` vacío y la con TTY completo (sirven como casos de prueba de `Option`).
- Las ejecuciones **reales** (`--apply`) no se hicieron (prohibido): el comportamiento real de `clean`, `optimize`, `uninstall` y `installer` con el `sudo`
  falso se infiere del código y de las pruebas `--dry-run`/de sondas, no de ejecuciones reales. Tampoco se probó con un ticket de sudo real
  (simulado con un `sudo` que sale 0).
- Las muestras con TTY mezclan stdout y stderr (pty) y el ruido del propio `script`.
- `clean --dry-run` completo con tope 1800 s; la ficha pide 300 s: esa tanda queda también como `clean-dry-run.*` (cortada, 142).
- Efectos en el Mac: ver sección 4 (`~/.config/mole/clean-list.txt`, `~/.cache/mole/*`).
- Contenedores: efímeros (`--rm`); ninguno queda.

## 13. Cómo repetirlo

Guiones en `docs/recon/mole-macos-assets/` (`run_sample.sh`, `tty_inner.sh`, `alarm.pl`, `drive*.sh`, `p18-test.sh`, `ablation.sh`,
registradores de `sudo`). `alarm.pl` equivale a `perl -e 'alarm 300; exec @ARGV'` (el entorno de la tarjeta no permite `perl -e` en línea).
