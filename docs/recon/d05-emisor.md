# D-05: emisor JSON de `clean` y `optimize` en los forks de Mole (R22)

Tarjeta `t_31143b89` · fase B · 2-12-2026. Cierra la parte de código de D-05 («parche con emisor JSON en el fork») para `clean` y
`optimize`. `installer` y `uninstall` quedan fuera (sección 8).

## 0. Resumen

- `mo clean --json` y `mo optimize --json` existen en **los dos forks** y, con `--dry-run` o sin él, imprimen en **stdout un único
  documento JSON** (una línea). El texto de siempre pasa a **stderr**. Sin `--json` la salida es la de antes, sin cambios.
- Un documento y no JSON Lines (sección 1): el informe se escribe una vez, al final; el contrato `ActionReport` es un objeto, no hay
  nadie que consuma eventos sueltos y en macOS el libro de cuentas solo se cierra al final (`render_clean_preview_from_ledger`).
- Parches: `vendor/patches/macos/0002-json-events.patch` (Mole `74b80d80`, sobre `1f1ed804`) y
  `vendor/patches/linux/0002-json-events.patch` (Mole-linux `d3c58179`, sobre `c3139645`). `git am` de 0001 y 0002 sobre el tag da
  **el mismo árbol** que el HEAD de cada clon (sección 7).
- Sin tocar el contrato: los siete campos de `ActionReport` salen tal cual; lo que sobra va en campos extra que un lector ignora
  (`v1.md` §0). Lo que no encaja está en la sección 5.

## 1. Decisiones de formato

| Decisión | Valor | Por qué |
|---|---|---|
| Un documento o JSON Lines | **Un documento**, compacto, una línea, al final de la ejecución | `ActionReport` es un objeto con `total_bytes` y `needs_privileges` agregados. En macOS el total sale del libro de cuentas al final; en Linux `optimize` solo conoce el resultado de cada tarea al terminarla. Un flujo de eventos obligaría a R5 a reensamblar lo que el emisor ya tiene |
| Dónde sale el JSON | **fd 7** (el stdout original); `exec 7>&1 1>&2` al arrancar | stdout queda solo con el JSON y nada más. El texto humano (spinners, avisos, errores que Mole imprime por stdout) no se pierde: va a stderr. Se eligió el 7 porque Mole ya usa el 3 (`lib/core/timeout.sh`) y el 9 (`lib/manage/update.sh`, `lib/clean/dev.sh`) |
| Si falla antes del informe | stdout vacío, código distinto de 0, mensaje en stderr | `v1.md` §0 ya trata «salida vacía o inválida» como `backend_failed`. Casos: root, falta una dependencia (`bc` en macOS), lista blanca ilegible, sin permiso de escritura en un `clean` real |
| Si se corta a medias (macOS: timeout o señal en una sección) | JSON con `complete:false` y `exit_status` = el código que sale | `perform_cleanup` sigue hasta el resumen y el informe lo recoge |
| `--json` sin `--dry-run` | Informe `mode:"applied"`. **En un Mac solo se ejecutó con `--dry-run`** (prohibido lo real). Lo real en Linux se probó en Docker; lo real de macOS, con pruebas Bats con secciones simuladas | Autorizaciones de R22 |
| Ayuda | `mo clean --help` y `mo optimize --help` listan `--json` (+1 línea) | Única diferencia de texto sin `--json`, a propósito |
| Seguridad | Sin cambios en reglas de Mole, sin `-y` ni `--noconfirm`, `MOLE_NO_SUDO` y P-18 intactos | Mandato de la tarjeta |

Código común: `lib/core/json_report.sh` (Bash 3.2, sin `jq`, sin sustitución de comandos en el camino caliente: escapado, id
`snake_case` único con sufijo `_2`, `_3`, la lista de elementos y la escritura final). Los dos forks llevan el mismo fichero salvo
`MOLE_JSON_OS` y los ayudantes de `clean` propios de Linux.

## 2. Esquema emitido (los dos SO)

```json
{ "emitter_version": 1, "command": "clean|optimize", "os": "macos|linux", "mode": "preview|applied",
  "complete": true, "needs_privileges": false, "total_bytes": 123456,
  "items": [ { "id": "…", "label": "…", "bytes": 1024, "count": 3, "needs_privileges": false,
               "status": "pending|done|skipped|failed", "detail": null } ],
  "review": [ { "label": "…", "detail": "…" } ] }
```

| Campo | Tipo | Significado |
|---|---|---|
| `emitter_version` | entero | `1`. Sube solo si el emisor cambia de forma incompatible (independiente de `schema_version`) |
| `command`, `os` | cadena | `clean`/`optimize`; `macos`/`linux` |
| `mode` | `preview` \| `applied` | `--dry-run` / ejecución real |
| `complete` | booleano | `false` si la ejecución se cortó (solo macOS `clean`) |
| `needs_privileges` | booleano | algún elemento con `needs_privileges` |
| `total_bytes` | entero o `null` | lo que Mole suma como total. `clean`: macOS `total_size_cleaned × 1024`, Linux `TOTAL_KB × 1024` (**no** cuenta lo que queda retenido por instantáneas, p. ej. btrfs: la fila sale con sus bytes y el total no). `optimize`: `null` en vista previa; en real, Linux `OPT_RECLAIMED_BYTES`, macOS `OPTIMIZE_CACHE_CLEANED_KB × 1024` |
| `items[].id` | cadena | `snake_case` único. Linux `clean`: del `label` (`pip_cache`, `package_cache_old_package_files`). macOS `clean`: de la sección (`user_essentials`). `optimize`: la acción del catálogo (macOS `cache_refresh`) o el nombre de la función de tarea sin `task_` (Linux `fonts`, `apt_autoremove`) |
| `items[].label` | cadena | etiqueta de Mole, en inglés, sin colores |
| `items[].bytes`, `.count` | entero o `null` | ver por SO |
| `items[].needs_privileges` | booleano | ver por SO |
| `items[].status` | `pending` \| `done` \| `skipped` \| `failed` | `ItemStatus` del contrato |
| `items[].detail` | cadena o `null` | ver por SO |
| `review[]` | lista | líneas que Mole solo **sugiere** al usuario con su comando (`⊙`), p. ej. `Core dumps · 2 dumps, 1MB, sudo rm …`, o «Skipped in this preview · Xcode». No son acciones: no entran en `items` |

Campos extra (un lector los ignora, `v1.md` §0): `optimize` → `outcomes` (conteo por resultado), por elemento `outcome` y
`messages[{kind,text}]`; macOS `clean` → `partial`, `exit_status`, y por elemento `partial` y `paths[]`.

## 3. Linux (`V0.8.0-linux`)

- **Dónde emite**: `report_line`, `skip_line` y `review_line` de `bin/clean.sh` (+1 línea cada una); `group_flush` pasa por ellas.
  No hace falta tocar los 25 sitios de llamada. `main` escribe el informe al final (`mole_json_clean_done`).
- **`report_line`** → elemento con `bytes = kb × 1024`, `count`, estado `pending` (vista previa) o `done` (real), `detail` = la nota
  entre paréntesis sin los paréntesis (`keeps 2`, `no longer downloadable`).
- **`skip_line`** → elemento `skipped` con `detail` = lo que va tras ` · ` (`skipped (whitelist)`, `skipped while apt or dpkg is
  running`). Dos casos son `pending` porque Mole **ejecutaría** el paso pero no puede dar tamaño: `Unused Flatpak runtimes · would
  run flatpak uninstall --user --unused` y `Journal logs older than 2 weeks · journal uses 8.4MB now`.
- **`needs_privileges`** sin adivinar etiquetas: `local MOLE_JSON_PRIV=1` en `clean_system_sudo_items` y `clean_apt_cache` (visible
  para las llamadas de dentro). Salen con `true` las tres etiquetas de C-16 (`Package cache, older versions`, `Package cache, old
  package files`, `Journal logs older than 2 weeks`) y el salto sin sudo.
- **Journal**: `bytes = null` (la cifra de Mole es el journal entero, no lo liberable), `status = pending`, `needs_privileges = true`,
  `detail = journal uses … now` (regla de `v1.md` §5.3).
- **Sin sudo en una ejecución real** (`MOLE_NO_SUDO=1`, o sin sesión): un solo elemento `Package cache and journal` (la etiqueta
  depende de las herramientas: `Package cache`, `Journal`, o las dos), `skipped`, `needs_privileges = true`, `detail =
  needs_privileges`, y `sudo` no se llama (Bats lo comprueba).
- **Paso con root que falla** (`paccache -rk2`, `apt-get autoclean`, `journalctl --vacuum`, `flatpak uninstall`): elemento `failed`
  (antes solo iba al registro de errores).
- **`optimize`**: `opt_line/warn/gray/sub/hint` guardan cada línea (`messages[]`, sin colores); `run_task` cierra un elemento por
  tarea con `status`/`detail` según el resultado de Mole (`applied` → `pending`/`done`; `failed` → `failed`; `unchanged`, `skipped`,
  `unavailable`, `attention` → `skipped` con `detail` igual al resultado). Ninguna tarea usa sudo: `needs_privileges` es siempre
  `false`; los comandos con `sudo` que Mole sugiere están en `messages` con `kind:"hint"`.

## 4. macOS (`V1.75.0`)

- **Un elemento por sección** (`System`, `User essentials`, `App caches`, `Browsers`, `Cloud & Office`, `Developer tools`, `Apps &
  utilities`, `Virtualization`, `Application Support`, …), no por regla. El nombre de la regla solo existe dentro de `_safe_clean_impl`
  y varias decenas de sitios registran sin pasar por él; la sección está en cada fila del libro de cuentas (`CURRENT_SECTION`). El detalle por
  fichero va en `items[].paths[]` (`path`, `bytes`, `count`, `covered_by`).
- **Vista previa**: `render_clean_preview_from_ledger` llama a `mole_json_clean_row` por fila (ya deduplicada y con `covered_by`). Los
  números son **exactamente** los del resumen de Mole: una fila cubierta por un ancestro medido aparece en `paths[]` con
  `covered_by` y no suma; una fila de tamaño desconocido suma su `count`, marca `partial:true` y su `bytes` es `null` en `paths[]`
  (en el elemento, `bytes` es el mínimo medido; `null` si no hay ninguna fila medida). Comprobado: la suma de `items[].bytes` es
  `total_bytes` y la de `count` es el «N items» del resumen.
- **Real**: `mole_add_cleaned_row` (`lib/core/file_ops.sh`, el único sitio por el que pasan todas las filas con resultado, según su
  propio comentario) añade la fila a su sección. Elementos `done`, sin `paths`.
- **Sin sudo** (siempre, por P-08): `System` no se ejecuta. Se añade el elemento `system` (`skipped`, `needs_privileges:true`,
  `detail:"needs_privileges"`, `bytes:null`), que es lo que Mole avisa en texto («System caches need sudo…»). Con una sesión sudo de
  verdad (no ocurre bajo P-08) la sección `System` saldría medida, con `needs_privileges:true`.
- **`optimize`**: un elemento por acción del catálogo (`optimize_task_finish`), `label` = nombre de la tarea, resultado como en
  Linux. `messages[]` solo recoge lo que pasa por `opt_msg`; las tareas que escriben con `echo -e` suelto salen con `messages` vacío
  (en la muestra, 3 de 19). `needs_privileges` = la tarea preguntó por `optimize_sudo_available`: en vista previa casi ninguna
  llega a preguntar, así que sale `false` (es lo que `v1.md` §5.3 ya decía: «hoy ninguno en `--dry-run`»).

## 5. Diferencias entre SO y lo que no encaja con `contracts/v1.md`

| Tema | macOS | Linux | Efecto en R5 |
|---|---|---|---|
| Granularidad de `clean` | sección (≈10 elementos) + `paths[]` | regla/grupo (≈8 elementos) | Mapear `items[]` tal cual. **No** aplanar `paths[]`: son ≈2500 filas (ver abajo) |
| `bytes` de un elemento | suma de las filas no cubiertas (mínimo si `partial`) | `kb × 1024` de la línea | `Option<u64>` |
| `count` | filas (cada fila cuenta sus «items») | `count` de la línea | `Option<u64>` |
| Paso de sistema | elemento `system` omitido (sin sudo) | medido y `pending` en vista previa; omitido en real | `needs_privileges` ya viene resuelto |
| `optimize.needs_privileges` | por consulta a `optimize_sudo_available` | siempre `false` | tal cual |
| `optimize` sin mensajes | 3 de 19 tareas | 0 | `messages` es opcional |
| `MOLE_NO_SUDO` | no existe (solo el `sudo` falso del `PATH`) | respetado (0001) | nada |

**Discrepancias con el contrato (no se ha cambiado `v1.md`):**

1. `v1.md` §3 nombra el parche `0002-json-emitters`; el fichero real, por la tarjeta, es **`0002-json-events.patch`**. R5, R8 y R20
   deben usar este nombre (y R4 corregir la frase).
2. §5.3 dice para macOS «`bytes` = `size_kb` × 1024 por fila del libro». El emisor da **un elemento por sección** y la fila queda en
   `paths[]`. Cabe en `ActionReport` (`id`, `label`, `bytes`, `count`, …) y la interfaz de «qué se va a limpiar» queda en 10 líneas en
   vez de 2500. Si R5 quisiera una fila por ruta, los datos están en `paths[]`; no hace falta otro parche.
3. §5.3: «`optimize`: `detail` = resultado de Mole» se cumple también para `applied` y `failed` (`detail:"applied"`), que el contrato
   no menciona.
4. Los elementos `Journal logs older than 2 weeks` (`pending`, `bytes:null`) y `Unused Flatpak runtimes` (`pending`, `bytes:null`)
   son vista previa de un paso que Mole **haría**; con `bytes:null` el total de la lista no los suma.
5. `total_bytes` de Linux no suma lo retenido por instantáneas (btrfs): la suma de `items[].bytes` puede ser mayor que `total_bytes`.
6. `data.needs_privileges` de `clean` en macOS será **siempre** `true` mientras se aplique P-08 (por el elemento `system`). El código 3
   de `--apply` solo se da si **todos** los elementos salen omitidos, y el resto sale `done`.

## 6. Límites

- **macOS, ejecución real**: no se ejecutó en el Mac (prohibido). Lo cubren las pruebas Bats con secciones simuladas en un
  contenedor Linux (`mole_add_cleaned_row` → `done`) y la lectura del código; **no** se ha visto un `mo clean --json` real de macOS
  con borrado. Tampoco hay `installer`/`uninstall`.
- **macOS, `clean --dry-run` tarda 5 a 9 minutos** (P-04). Hubo además **tres ejecuciones seguidas** (también con el HEAD anterior,
  sin el emisor) que se quedaron paradas en `opendir` justo tras «Crash reporter data» y vencieron el temporizador (código 142); la
  cuarta pasó. Es del entorno (probablemente un permiso de macOS sin atender en una sesión sin pantalla), no del emisor, pero R5 debe
  tratar el tiempo agotado como `backend_failed` (ya lo hace `v1.md` §0).
- **Tamaño**: el JSON de macOS `clean --dry-run` pesa ≈375 KB (2515 filas en `paths[]`) y el texto de stderr ≈16 KB. R5 debe leer
  stdout hasta el final y no limitar el búfer.
- **stderr** lleva ahora todo el texto humano (antes iba por stdout). R5 puede ignorarlo y usarlo solo para el mensaje de
  `backend_failed`.
- **UTF-8**: rutas con bytes no válidos (posibles en Linux) saldrían tal cual y harían inválido el JSON para un lector estricto. No
  hay conversión; en la práctica los nombres de Mole son ASCII/UTF-8.
- **Texto de `optimize` en macOS**: ver sección 4 (`messages` incompleto).
- **El emisor no cambia el exit status**: `optimize` sale con 1 si una tarea falló (Linux y macOS) y el informe se imprime igual;
  `clean` de macOS sale con el código de cancelación (124, 130…) y `complete:false`.
- **No se probó**: Arch con `bats tests/` completo (solo Debian arm64, como pide la tarjeta); las muestras de Arch se hicieron en
  amd64 emulado.

## 7. Verificación (transcripciones en el informe de la tarjeta)

| Qué | Linux | macOS |
|---|---|---|
| Commit en la rama `crewdeck` | `d3c58179` (padre `c3139645`) | `74b80d80` (padre `1f1ed804`) |
| Líneas | +220 módulo, +26/−4 `clean.sh`, +38 `optimize.sh`, +26/−4 `tasks.sh`, +1 `common.sh`; tests +182 | +145 módulo, +92 `clean.sh`, +7 `optimize.sh`, +39 `outcomes.sh`, +6 `tasks.sh`, +3 `file_ops.sh`, +2 `help.sh`, +1 `common.sh`; tests +221 |
| Tests nuevos | `tests/clean_json.bats` (9), `tests/optimize_json.bats` (5): 14, **14 fallan sin el emisor** (RED) | `tests/clean_json.bats` (7), `tests/optimize_json.bats` (4): 11 |
| `bats tests/` completo | Debian bookworm arm64, usuario `mole`: **295 ok, 0 not ok** (281 + 14) | Contenedor Linux arm64 (`golang:1.26.10-bookworm`, usuario `mole`), sin macOS: muchos tests de macOS fallan allí **con y sin** el emisor. Base `1f1ed804`: 2556 ok / 923 not ok; con el emisor: **2570 ok / 920 not ok**. Los conjuntos de `not ok` coinciden; las únicas diferencias son artefactos de `.git`: 2 tests de `clean_dev_caches.bats` fallan si el árbol tiene `.git` (también en `1f1ed804` con `.git`) y 5 de `scripts.bats` fallan si no lo tiene. Los 11 nuevos pasan; 10 de 11 fallan sobre la base (el 11.º, «sin --json no se añade nada», es el de control). Un test de `purge.bats` se cuelga en el contenedor con y sin emisor: desde `purge.bats` los ficheros se corrieron uno a uno con tope de 240 s |
| `git am` 0001 + 0002 sobre el tag | árbol idéntico al HEAD del clon (`4fcb8b52`) | árbol idéntico (`66f30794`) |
| Salida sin `--json` | igual byte a byte: el texto de `--dry-run` sin `--json` es igual al stderr con `--json` (Debian y Arch, `clean` y `optimize`) | `optimize`: igual salvo la cifra viva de memoria virtual; `clean`: 312 líneas contra 312, 5 diferencias, todas cifras vivas (espacio libre, cachés, Docker) |
| `jq .` de las muestras | exit 0 en las 8 (2 comandos × 2 modos × 2 distros) | exit 0 en las 2 |

Muestras nuevas (sin TTY; carpetas nuevas, las vigentes no se tocaron): `contracts/samples/linux/{debian-arm64,arch-amd64}/{clean-json,
optimize-json}/` (`notty.*` = `--dry-run --json`; `real.*` = ejecución real con `MOLE_NO_SUDO=1` en el contenedor) y
`contracts/samples/macos/{clean-json,optimize-json}/` (solo `--dry-run --json`, `MO_NO_OPLOG=1`, `sudo` falso delante en el `PATH`,
temporizador de `alarm.pl`). **Anonimizado** en las de macOS con `sed`: usuario → `user`, host → `host`, nombres de proyecto del
disco → `project-a/b/c` y `Projects`. Siguen ahí datos no secretos (inventario de aplicaciones y cachés); antes de publicar el repo
(D-16) hay que revisarlas con el resto de muestras.

## 8. Qué queda sin hacer

- **`installer`** (≈30-40 líneas: tres arrays paralelos + `--json`/`--list` en `main`; borrado real exige un `--yes`) y
  **`uninstall`** (≈60-80 líneas en `lib/uninstall/batch.sh`; además `software --apply` en macOS necesita un `--yes` que no existe).
  Fuera del alcance de R22 (solo `clean` y `optimize`).
- **R5** (`MoleBackend`) debe: llamar a `mo clean|optimize [--dry-run] --json`, leer solo stdout, validar JSON y `command`/`os`/`mode`,
  copiar `mode`, `needs_privileges`, `total_bytes` y los siete campos de cada elemento a `data`, y tratar stdout vacío o inválido
  como `backend_failed`. Los paquetes (R8/R20) deben incluir `0002-json-events.patch`; `core-package.md` y `schema_compat` no cambian.
- Regenerar las muestras y el parche con cada actualización de Mole (P-13): el parche toca 10 ficheros en macOS y 7 en Linux, casi
  todos con líneas de una sola sentencia; el riesgo de conflicto está en `bin/clean.sh` y `lib/optimize/tasks.sh`.

## 9. Cómo repetirlo

```
git -C ~/Developer/Mole show 74b80d80 --stat ; git -C ~/Developer/Mole-linux show d3c58179 --stat
docker run --rm -v ~/Developer/Mole-linux:/repo-ro:ro golang:1.26.10-bookworm …  # bats tests/ como usuario mole (bats-debian.sh de R2)
# Linux: scripts/build-release.sh 0.8.0 sobre `git archive HEAD`, instalar con install.sh --archive y ejecutar `mo clean --dry-run --json`
# macOS: PATH=/tmp/nosudo:$PATH MO_NO_OPLOG=1 ALARM_SECS=1500 perl docs/recon/mole-macos-assets/alarm.pl <árbol>/mo clean --dry-run --json
```
