# Cómo actualizar Mole

Hay dos caminos y conviene no confundirlos:

| | Para quién | Qué hace |
|---|---|---|
| **`crewdeck core update`** (macOS, origen por defecto `github:tw93/Mole`) | Cada máquina, uso normal | Baja la **última release oficial de tw93/Mole**, comprueba el SHA256 de los binarios, **le aplica la serie de parches de Crewdeck en la propia máquina** (`patches/macos/`, embebida en el binario `crewdeck`), la prueba e instala conservando `previous`. Sin el repo y sin Docker; necesita red y `patch` (viene con macOS). Detalle: «Actualizar desde la release oficial» más abajo y 12.11 de `docs/plan.md` / `contracts/core-package.md`. |
| **`scripts/update-mole.sh` + paquete propio firmado** | El mantenedor (en el Mac, con Docker) y las máquinas sin red o sin `patch` | Preparar, aceptar, empaquetar y publicar un Mole parcheado ya compilado (el resto de este documento); las máquinas lo reciben con `crewdeck core update --from <carpeta\|URL>` o desde `github:<dueño>/crewdeck`. |

Nunca se instala un Mole oficial **sin parchear**: el contrato v1 depende de los parches (emisor `--json` de `clean` y `optimize`, guarda de `mo update`). Si un parche no aplica contra una release nueva, el cliente no instala nada y sigue con la versión parcheada anterior.

## Actualizar desde la release oficial (en cada máquina, macOS)

```
crewdeck core update --check        # solo consulta (1 petición a la API); no baja ni instala nada
crewdeck core update                # última release oficial + parches + prueba de humo; atómico
crewdeck core update --version V1.74.0   # un tag concreto (también uno más antiguo que el instalado)
crewdeck core update --reinstall    # vuelve a construir desde la release oficial (p. ej. al pasar de un paquete propio 1.75.0-cd1 al construido aquí)
crewdeck core rollback              # vuelve a `previous`
crewdeck core status                # origen (github:tw93/Mole), versión 1.75.0+cd1, parches y si hay una más nueva
```

- El origen sale de `--from` > `core_source` de `~/.config/crewdeck/config.toml` > `github:tw93/Mole` (macOS). Para usar el paquete propio: `--from <carpeta|URL>` o `core_source = "github:<dueño>/crewdeck"`.
- La versión se muestra como `<Mole>+cd<N>` (`1.75.0+cd1`): versión oficial más el nivel de la serie de parches (`level` en `patches/macos/series.json`; `1.75.0-cd1` en nombres de directorio y en el JSON).
- La primera instalación hace lo mismo: tras copiar `crewdeck`, `crewdeck core update` instala el Mole oficial ya parcheado (`install.sh --official-mole` lo encadena). `install.sh --from <dist>` sin esa opción sigue instalando el paquete propio.
- Límite de la API de GitHub sin token: 60 peticiones/hora. `status` y `--check` gastan 1; `update`, unas 4. Con el límite agotado el mensaje dice a qué hora se restablece; `CREWDECK_GITHUB_TOKEN` o `~/.config/crewdeck/github-token` lo amplían (12.5).
- Linux: la release oficial no trae binarios Linux, así que este camino no existe allí (`core_package_not_found`); en Linux se usa el paquete propio.

### Cuándo usar el paquete propio

Sin red o con red restringida, sin `patch`, en Linux, para instalar una versión probada y firmada por el mantenedor, o cuando una release nueva todavía no tiene su serie de parches regenerada (el camino oficial se niega y el paquete propio sigue sirviendo).

### Cuando un parche no aplica a una release nueva

`crewdeck core update` sale con 6 (`core_incompatible`) diciendo qué parche falló y contra qué versión de Mole; no cambia nada. El mantenedor:

```
scripts/update-mole.sh patches [<tag>]   # sin tag, el último V<x>.<y>.<z>; clona en target/update-mole/patches-<tag>/ y aplica la serie parche a parche
```

Sale con 0 si toda la serie aplica (limpia o con desplazamiento), y con **20** si alguno no: deja el clon con los parches anteriores ya confirmados y los rechazos en `*.rej`, y explica cómo regenerar el parche (`git diff HEAD > patches/macos/<n>.patch`), subir `level`, anotar el tag y su commit en `tested` y copiar la serie a `vendor/patches/macos/` (un test comprueba que son idénticas). Después, `cargo test -p crewdeck-core --test pkg_upstream` y la prueba real con `HOME` de scratch. Es el mismo comando que `check` recomienda cuando hay un tag nuevo de macOS.

### Pruebas

`core/tests/pkg_upstream.rs`: API de GitHub falsa en 127.0.0.1 con zip, binaries y `SHA256SUMS` de ejemplo y una serie de parches generada con `diff -u`. Cubre instalación limpia desde cero, actualización 1.75.0 → 1.76.0 con un parche que aplica con desplazamiento, fuzz hasta el límite y no más, parche en conflicto, smoke que falla (`clean_json`, sondeos `sudo -n` sí y escalada no), hash incorrecto, tag movido, arquitectura equivocada y Linux, límite de la API y sin red, descarga cortada, zip y tar maliciosos, ya al día, más antigua y rollback.

Lo hace `scripts/update-mole.sh` (P-13). Solo necesita `git`, `docker`, `jq`, `curl` y `sha256sum` o `shasum`; en macOS, además, `perl` y `script(1)`, que ya trae el sistema. Sus piezas están en `scripts/update-mole/`.

## Cuándo y cuándo no

- Antes de cada versión de Crewdeck, o cuando quieras traer arreglos de Mole. `scripts/update-mole.sh check` dice si hay algo nuevo; solo lee y tarda segundos.
- **Nunca con `mo update`** (tampoco `--nightly`). El Mole de Crewdeck lleva parches (el bloqueo de sudo, la guarda de P-18 y el recorte que se marque) y vive en `~/.local/share/crewdeck/mole-<ver>/`. En Linux `mo update` se niega a actuar fuera de `~/.local/share/mole` (H-22, H-34); en macOS no se negaría (H-36) y lo impide el parche de P-18. Es a propósito: si actuara, pondría el Mole oficial sin el bloqueo de sudo.
- Quien usa Crewdeck recibe el Mole nuevo con **`crewdeck core update`** en cada máquina: en macOS, directamente de la release oficial de tw93/Mole con los parches aplicados allí (sección anterior); con el paquete propio publicado (D-15) o copiado a mano (`--from <carpeta>`) en Linux y cuando se prefiera. Nunca compila en la máquina de destino.
- No hay tarea programada. Si algún día se quiere un aviso periódico, sería una tarea aparte con su autorización.

## Comandos

```
scripts/update-mole.sh check                                                  # tags y puntas nuevos de main y linux; no cambia nada
scripts/update-mole.sh linux [<ref>] [--quick] [--patches <dir>] [--build-rev <N>]   # sin ref: último V*-linux
scripts/update-mole.sh macos [<ref>] [--patches <dir>] [--build-rev <N>]             # sin ref: último V* de main (sin -linux ni -windows)
scripts/update-mole.sh accept <linux|macos> <ref> [--allow-untagged] [--yes]
scripts/update-mole.sh patches [<tag>]                                        # la serie de patches/macos/ contra una release oficial; sale con 20 si un parche no aplica
```

- `<ref>`: tag, rama (`linux`, `main`) o commit (7 a 40 hex).
- `--quick`: solo Debian arm64 (sin Arch x86_64 emulado). Solo Linux.
- `--patches <dir>`: otra serie de parches, para reintentar después de resolver un conflicto. Por defecto, `vendor/patches/<so>/`.
- `--build-rev <N>`: el `N` de `-cd<N>` del paquete. Por defecto 1, y 2 si el commit es el mismo del lock (así se prueba el procedimiento sin que el paquete se confunda con el vigente).
- `--yes`: solo para pruebas en una copia del repo; en el repo real, `accept` pregunta y exige un terminal.

Variables de entorno, solo para pruebas: `SAMPLE_TIMEOUT` (segundos por muestra, 300), `UPDATE_MOLE_CODE` (carpeta de código contra la que se prueba el mapeo; por defecto el repo) y `UPDATE_MOLE_CARGO_TARGET` (destino de `cargo`; por defecto `target/update-mole/_cache/cargo-target`).

## `check`

`git ls-remote` del `upstream` de `vendor/mole.lock`. Filtra tags con expresiones exactas (macOS `^V[0-9]+\.[0-9]+\.[0-9]+$`, Linux `^V[0-9]+\.[0-9]+\.[0-9]+-linux$`; los `-windows` se ignoran), pela los tags anotados a su commit, ordena por versión y muestra por SO: versión fijada, últimos tags, tags más nuevos que el fijado, punta de la rama y si coincide con un tag o con el commit fijado. Para Linux añade las filas nuevas de la tabla «Releases» de `docs/ledger.md` de la rama `linux` (descargado con `curl`; si no está disponible lo dice). No escribe nada. Sale con **0** si no hay tags nuevos y con **10** si los hay. Una punta de rama sin tag no cuenta como novedad: se muestra y se puede probar a propósito con `update-mole.sh linux linux`.

## `linux` y `macos`: el ciclo

Todo va a `target/update-mole/<so>-<commit7>/` (si ya existe, para con 2 y pide borrarlo a mano) y las muestras a `contracts/samples/candidates/<so>-<versión de Mole>+<commit7>/` (también carpeta nueva; si existe, para con 2). Nada más se toca: ni `vendor/`, ni las muestras vigentes, ni el código, ni Git. Los clones parciales para resolver refs se guardan en `target/update-mole/_cache/`.

El candidato contiene: `REPORT.md`, `RESULT` (el código de salida), `candidate.env`, `mole.lock.new`, `patches.new/`, `dist/core/<so>/` (el paquete, sin firmar), `unpacked/` (los árboles desempaquetados), `logs/` y, en Linux, `linux-out/` (transcripciones de cada contenedor).

| # | Paso | Detalle | Si falla |
|---|---|---|---|
| 1 | Resolver la versión | Ref → commit, pelando tags anotados (`^{commit}`); el commit tiene que pertenecer a la rama del SO (`git merge-base --is-ancestor` en un clon parcial `--filter=blob:none`). Si es el mismo commit del lock, lo dice y sigue. Escribe `mole.lock.new`: igual que el vigente salvo `ref` y `commit` de ese SO (un commit sin tag se fija con `ref = <rama>`). | 2 |
| 2 | Parches, compilación y paquete | `scripts/build-mole.sh <so> --lock mole.lock.new --patches <vendor/patches/<so> o --patches> --out dist --package --build-rev <N> --keep`: clona el commit, verifica el hash, aplica con `git am --3way`, compila los binarios Go en Docker con la imagen que pide el `go.mod` del commit y deja el **paquete candidato** en `dist/core/<so>/` (`contracts/core-package.md`). Después `sha256sum -c SHA256SUMS`, desempaqueta cada arquitectura y comprueba cada fichero contra su `manifest`, y regenera la serie con `git format-patch` en `patches.new/` (mismos nombres que la serie de partida), indicando por parche si quedó idéntico, si cambió solo el contexto o si cambió el contenido. Sin firma: la firma real es humana (D-17). | 20 si un parche no aplica (nombra el parche y el clon con el `git am` a medias); 30 si falla la compilación, el empaquetado o los checksums |
| 3 | Muestras nuevas | Misma estructura que las vigentes; las listas de comandos están en `scripts/update-mole/samples.<so>.txt` (tomadas de `docs/recon/mole-{linux,macos}.md` y del emisor JSON de R22). Solo lecturas y `--dry-run`, `MO_NO_OPLOG=1`, `timeout` de 300 s, sin TTY (`</dev/null`) y con TTY (`script`), usuario no root. **Linux**: en Docker, Debian arm64 y Arch x86_64 (o solo Debian con `--quick`); el paquete se desempaqueta en `~/.local/share/crewdeck/mole-<ver>` del usuario `u`, que es la disposición real de una instalación. Las dos muestras `real` (`clean --json` y `optimize --json` ejecutados de verdad con `MOLE_NO_SUDO=1`) se hacen **solo** dentro del contenedor desechable, sobre datos sintéticos. **macOS**: en el Mac, con el `mo` del paquete desempaquetado, solo `--dry-run`, `--json` de lectura y `--list`, con el `sudo` falso de P-08 delante (que además anota cada sondeo). Tarda unos 10 minutos (`clean --dry-run --json` en un Mac real: 5-9). | 30 |
| 4 | Diff de esquema | `scripts/update-mole/schema-diff.sh`: por cada JSON, el conjunto `ruta → tipo` con jq (índices de lista como `[]`), vigente frente a candidato. Campo quitado o tipo cambiado a otro que no era ya posible: **AVISO de mapeo roto**. Campo nuevo, o `null` frente a otro tipo: informativo. Salidas de texto (`clean`, `optimize`, `uninstall`, `purge`): etiquetas de línea normalizadas (sin cifras ni tamaños); una etiqueta privilegiada de C-16 o de `optimize` que desaparece es AVISO. Un campo opcional (`omitempty`) que falta solo porque el entorno de la muestra es distinto también sale como AVISO: lo decide una persona. | 10 (aviso) |
| 5 | Vigilancia | `scripts/update-mole/watch.sh`: `git log` de `<viejo>..<nuevo>` limitado a los productores de datos (Linux: `cmd/status`, `cmd/analyze`, `bin/clean.sh`, `bin/uninstall.sh`, `lib/optimize`, `lib/core/common.sh`, `bin/update.sh`; macOS: las equivalentes, más `lib/core/sudo.sh` y `lib/manage/update.sh`). Diff de las líneas de `lib/` y `bin/` que mencionan `sudo` (línea nueva: AVISO, revisar P-08). Guarda de `mo update`: en Linux, `mole_runs_installed_tree` definida en `lib/core/base.sh` y usada en `bin/update.sh`; en macOS, el parche `0001-no-self-update.patch` sigue aplicando y `update_mole` llama, en sus primeras 30 líneas, a la función que comprueba `.crewdeck-manifest.json` (`mole_is_crewdeck_managed`; P-18). Linux: filas nuevas del ledger. Cubre los cambios de significado que el diff de campos no ve (H-30). | 10 (aviso); 50 si falta la guarda |
| 6 | Tests | **Mapeo:** `CREWDECK_SAMPLES=<muestras> cargo test --locked -p crewdeck-core --test mole_map` en Docker (`rust:1-bookworm`, usuario no root); las muestras son las candidatas del SO y las vigentes del otro. **No escalada (Linux, Debian arm64):** el paquete candidato desempaquetado en el `$HOME` de un usuario no root con sudo NOPASSWD y registrador; cuatro pasadas de `mo clean` real y `mo uninstall --yes xterm`: A) con el `sudo` falso de P-08 en el `PATH` y `MOLE_NO_SUDO=1` (como ejecuta Crewdeck), B) solo `MOLE_NO_SUDO=1`, C) solo el `sudo` falso, D) control sin ninguna de las dos. A, B y C deben dejar `/tmp/sudo.calls` vacío; D tiene que registrar llamadas (si no, el parche no muerde y la prueba no demuestra nada: aviso). **`mo update`:** `mo update`, `mo update --force` y `mo update --nightly` desde el árbol de Crewdeck, en un contenedor sin red: salida distinta de 0, ningún intento de `curl`/`wget`/`git`/`go`/`sudo` y `$HOME` sin cambios. **6b:** si existe el binario musl de `crewdeck` (`target/musl/aarch64-unknown-linux-musl/release/crewdeck`), en Docker como no root `crewdeck core update --from dist/core/linux/` (el paquete vigente), luego `--from <candidato>/dist/core/linux/` y `crewdeck doctor` con salida 0; sin binario o sin paquete vigente, `pendiente`, que no cuenta como fallo. **macOS:** mapeo en Docker; la guarda de `mo update` (P-18) en Docker con el árbol de macOS y su marcador; `--dry-run` con el `sudo` falso delante (un prompt de contraseña en una muestra es fallo); lo que ejecuta `crewdeck` en el Mac sale `pendiente (A-01)` si no hay `cargo`. | 40 mapeo; 50 escalada o guarda; 30 si no se pueden ejecutar o 6b falla |
| 7 | Informe | `REPORT.md` y resumen por pantalla: versión anterior y nueva (`0.8.0+5727040` si no hay tag, H-31; paquete `0.8.0-g5727040-cd1`), Go usado, parches aplicados y si cambiaron, paquete generado con su `sha256`, `SHA256SUMS`, muestras generadas, avisos de esquema y de vigilancia, tests, veredicto y siguiente paso. Guarda el código en `RESULT`. Sin commit y sin tocar `vendor/`. | n/a |

Un fallo en el paso 1, 2 o 3 detiene el ciclo y deja el informe parcial con lo hecho hasta ahí (`Último paso alcanzado`). Los pasos 4 a 6 se ejecutan siempre, salvo que los anteriores no hayan dejado nada que probar.

**Veredicto y código de salida** (manda el peor; el orden de gravedad es 10 < 40 < 30 < 20 < 50):

| Código | Veredicto | Qué significa |
|---|---|---|
| 0 | LISTO | Sin avisos; tests y no escalada pasan. Se puede aceptar. |
| 10 | REVISAR | Todo pasa pero hay avisos (esquema, vigilancia, `sudo` nuevo, ledger, control de no escalada). Decide una persona. |
| 20 | PARCHE | Un parche no aplica. |
| 30 | COMPILACIÓN | Falla la compilación, los checksums o la toma de muestras (o un error interno del script). |
| 40 | MAPEO | Los tests de mapeo fallan con las muestras nuevas. |
| 50 | SUDO | Se registró una llamada a sudo, `mo update` no queda inerte o falta su guarda. No se acepta nunca así. |
| 2 | USO | Ref inválida o fuera de su rama, carpeta ya existente, Docker no disponible, opción desconocida. |

## Aceptar (solo con confirmación del usuario)

`accept <so> <ref>` busca el candidato por la ref escrita en el ciclo, por el tag o por el commit (si hay varios, pide el commit completo) y lee su `RESULT`. **Rechaza 20, 30, 40 y 50** (salida 2, sin tocar nada); con 10 vuelve a enseñar los motivos; rechaza una ref sin tag salvo `--allow-untagged` (P-01: se fijan releases); en el repo real exige un terminal y pide que se escriba la versión del paquete para confirmar. Copia `mole.lock.new` a `vendor/mole.lock` y `patches.new/*.patch` a `vendor/patches/<so>/` (quita de ahí los parches numerados que el candidato ya no tiene). No toca muestras, código ni Git. **Nunca se ejecuta sin que el usuario lo haya confirmado por escrito**; sus pruebas se hacen en una copia del repo con `--yes`.

Después, a mano o en una tarjeta de `programador-p`:

1. Promover las muestras: sustituir `contracts/samples/<so>/…` por las de `contracts/samples/candidates/<so>-<ver>+<commit7>/<so>/` (o conservar las dos mientras se ajusta el mapeo). Las de macOS son el estado real del Mac (usuario, host, IP, apps): revisarlas antes de versionarlas.
2. Si hubo AVISO de esquema o código 40: ajustar `core/src/backend/mole_map/` y sus tests.
3. Si cambia el contrato publicado: subir `schema_version` y actualizar `contracts/v1.md`. Lo decide el usuario. Si el Mole nuevo solo funciona con el mapeo nuevo, el paquete se genera con `min_crewdeck` = la versión de Crewdeck que trae ese mapeo (`contracts/core-package.md`).
4. `scripts/build-mole.sh <so> --package --build-rev <N> --out dist/` (el `N` que dice `accept`), tests y, con A-04, un commit semántico (`chore(mole): linux 0.8.0 → 0.9.0`).
5. Llevar el paquete a las máquinas: publicarlo (siguiente apartado) o copiar `dist/` y ejecutar en cada máquina `crewdeck core update --from <carpeta>/core/<so>/`.

## Publicar (humano; requiere A-05, A-06 y A-09)

Ninguna tarjeta publica. Pasos del usuario en el Mac:

1. Una sola vez, si se acepta D-17: `docker run --rm -it -v ~/.config/crewdeck-release:/k debian:bookworm sh -c 'apt-get update -qq && apt-get install -y -qq minisign && minisign -G -p /k/minisign.pub -s /k/minisign.key'` (pide la contraseña, que solo conoce el usuario); `chmod 600 ~/.config/crewdeck-release/minisign.key`; copiar `minisign.pub` a `keys/crewdeck-core.pub` del repo y guardar copia de la clave secreta fuera del Mac. Las builds siguientes de `crewdeck` la embeben y exigen firma.
2. `scripts/build-mole.sh <so> --package --sign ~/.config/crewdeck-release/minisign.key --out dist/` (pide la contraseña en el contenedor; Crewdeck no la ve ni la guarda).
3. Crear en GitHub la release `core-<so>-<ver>` (p. ej. `core-linux-0.9.0-cd1`), título «Crewdeck core: Mole <ver> modificado para Crewdeck», y subir **todo** `dist/core/<so>/`: paquetes, `manifest`, `mole-<ver>-src.tar.gz`, `index.json`, `SHA256SUMS` y `SHA256SUMS.minisig`. Con la web de GitHub o con `gh` en un contenedor; nunca con un token guardado en el repo (D-16).
4. Activar una vez las releases inmutables del repo (H-39).
5. En cada máquina: `crewdeck core status` (dice si hay versión nueva) y `crewdeck core update`.

Primera instalación del mini PC: copiar `dist/` desde el Mac (`scp -r dist minipc:`) y ejecutar `./dist/install.sh --from ./dist`. Así la primera copia de `crewdeck` (que lleva la clave pública) llega por un canal que controla el usuario (riesgo «primera instalación», sección 9 del plan).

## Si un parche no aplica (código 20)

1. El informe nombra el parche y el clon donde quedó el `git am` a medias (`target/update-mole/<so>-<commit7>/work/<so>.*/mole-src`).
2. En el clon de trabajo (`~/Developer/Mole-linux` o `~/Developer/Mole`): `git fetch --tags origin`, `git switch -c crewdeck-<versión> <commit>`, `git am --3way <repo>/vendor/patches/<so>/*.patch`, resolver y `git am --continue`.
3. `git format-patch <commit>..HEAD -o <dir>`, borrar el candidato anterior (`target/update-mole/<so>-<commit7>/`) y reintentar con `scripts/update-mole.sh <so> <ref> --patches <dir>`.
4. Si upstream ya resolvió lo que hacía un parche, quitarlo es decisión humana y se anota en el informe.

## Qué hace el script y qué decide una persona

| Automático (script) | Humano |
|---|---|
| Buscar versiones, resolver y verificar el commit | Decidir si se actualiza y a qué versión |
| Aplicar parches (`--3way`), compilar, empaquetar, checksums | Resolver conflictos de parches |
| Regenerar muestras en carpeta nueva | Promover muestras a vigentes |
| Diff de esquema, vigilancia, `sudo`, ledger, guardas de `mo update` | Ajustar el mapeo; subir `schema_version` |
| Tests de mapeo y de no escalada (y `core update` si hay binario) | Confirmar `accept` |
| Informe y veredicto | Commit (A-04), firma (D-17), publicación (A-05, A-06, A-09) y `crewdeck core update` en cada máquina |

## Diferencias con la sección 10 del plan

- Se añade `--build-rev <N>` (el plan lo usaba solo internamente).
- Las salidas de `accept` ante un veredicto rechazado, una ref sin tag o una confirmación fallida son **2** (uso), no el veredicto original.
- La prueba de no escalada tiene cuatro pasadas (A a D) en vez de dos, y `mo update --force` se prueba además de `--nightly`.
- Las muestras `real` de Linux (`clean --json`, `optimize --json` reales) se toman solo dentro del contenedor.
- En macOS, la guarda de P-18 se prueba en Docker con el árbol de macOS y su marcador, sin red; las muestras se toman en el Mac con el `sudo` falso. Mole crea su propio registro (`~/Library/Logs/mole`, `~/.cache/mole/tmp`) al arrancar, antes de la guarda: esas rutas se anotan pero no cuentan como cambio en `$HOME`.
- Si el Mac tiene la caché de Mole caliente, `uninstall --list` ya no sale con tamaños `--` y el test de mapeo (que exige esa lista en frío) usaría una muestra sin ellos: el informe lo dice y para el test se usa la muestra en frío vigente.
- El diff de esquema da AVISO, con otro commit, cuando una etiqueta de `optimize` desaparece (algunas dependen del estado de la máquina, p. ej. «Disk was a bottleneck…»): es un falso positivo posible de las salidas de texto y lo decide una persona. Con el mismo commit que el lock (`SAME_COMMIT=1`) solo sale como informativo.

## Tag no probado (`--allow-untested-tag`)

El zip del código de una release no figura en `SHA256SUMS`. Para un tag que **Crewdeck probó** (`tested` en
`patches/macos/series.json`) el zip se ancla al commit registrado. Para un tag **no probado** no hay nada contra qué
anclarlo: solo protegen TLS hacia GitHub y el `SHA256SUMS` del propio release (que sirve el mismo origen). Por eso:

- `crewdeck core update` **se niega** con un tag no probado y no descarga nada del código:
  `tag no probado: V1.76.0; origen GitHub por TLS sin verificación de código; usa --allow-untested-tag V1.76.0 o espera a que se pruebe`
  (`core_incompatible`, salida 6).
- `crewdeck core update --allow-untested-tag V1.76.0` lo instala. Solo vale para **ese** tag (con o sin `V`); otro tag sigue
  rechazado. Es solo del CLI: la app no actualiza Mole sola ni expone el flag.
- Con la confirmación, la prueba de humo (el único momento en que se ejecuta ese código antes de instalarlo) corre **aislada**:
  `HOME` apuntando a una carpeta de scratch que se borra al terminar, el `sudo` falso de siempre (`MOLE_NO_SUDO=1` y un
  registrador delante en el `PATH`: cualquier `sudo` que no sea un sondeo `-n` falla la prueba) y, en macOS, cada `mo` bajo
  `sandbox-exec` con `(deny network*)`. Si en macOS falta `/usr/bin/sandbox-exec`, la instalación aborta (`core_smoke_failed`,
  paso `isolation`).
- **Lo que el aislamiento NO es** (comprobado en un Mac real con el Mole 1.75.0 instalado): no es un contenedor. Solo se cambia
  `HOME`; el código puede seguir leyendo y escribiendo ficheros del usuario fuera de él (no hay sandbox de ficheros). La red sí
  queda cortada (comprobado: `curl` a un servidor local da 200 sin sandbox y «Couldn't connect» dentro). Efecto secundario real:
  `sandbox-exec` no puede ejecutar binarios setuid (`/bin/ps`: `Operation not permitted`), así que `mo status` avisa
  `collect failed … /bin/ps` y sale con 0 con datos parciales; la prueba lo admite. Fuera de macOS (solo las pruebas en Linux)
  no hay aislamiento de red: el envoltorio solo cambia `HOME`.
- Un tag **probado** no pasa por nada de esto (comportamiento de siempre: sin flag y sin aislamiento).
- Tras instalarlo, `tested` sigue sin incluir el tag: la serie solo se amplía con `scripts/update-mole.sh` y una prueba real.
