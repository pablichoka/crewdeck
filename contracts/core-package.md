### 12.2 Formato de paquete y carpeta de origen (`format: 1`)

Versión de paquete `<ver>`: `<mole_version>-cd<N>` para un tag de Mole (`0.8.0-cd1`), `<mole_version>-g<commit7>-cd<N>` para un commit sin tag (`0.8.0-g5727040-cd1`, solo pruebas o con `--allow-untagged`). `N` (`--build-rev`) sube cuando cambian los parches o el recorte sin cambiar Mole. Sin `+` en nombres (las URL de assets lo complican).

Una **ubicación de origen** contiene una sola versión para un SO, con todas sus arquitecturas. `build-mole.sh <so> --package --out <out>` la deja en `<out>/core/<so>/`:

```
core/linux/
  mole-0.8.0-cd1-linux-aarch64.tar.gz        # árbol de Mole para esa arquitectura
  mole-0.8.0-cd1-linux-aarch64.manifest.json
  mole-0.8.0-cd1-linux-x86_64.tar.gz
  mole-0.8.0-cd1-linux-x86_64.manifest.json
  mole-0.8.0-cd1-src.tar.gz                   # fuente correspondiente (12.7)
  index.json                                  # qué hay en esta ubicación (12.4)
  SHA256SUMS                                  # sha256 de todo lo anterior, formato sha256sum
  SHA256SUMS.minisig                          # solo con --sign (12.6)
```

macOS: `core/macos/` con `…-macos-aarch64.*` (el Mac es arm64; `x86_64` solo si alguien lo pide). Arquitecturas con los nombres de Rust (`std::env::consts::ARCH`): `aarch64`, `x86_64`; SO: `linux`, `macos`.

Archivo `.tar.gz`: una carpeta raíz `mole-<ver>-<os>-<arch>/`; solo ficheros regulares y directorios (sin enlaces, dispositivos ni rutas absolutas o con `..`), permisos `644` o `755`, dueño `0:0` numérico. Contenido Linux: lo que empaqueta `build-release.sh` (H-20). Contenido macOS: el árbol mínimo que fije R1 (H-37). En los dos, además, `LICENSE` de Mole y `CREWDECK-NOTICE.md` (12.7).

Carpeta `dist/` completa (la que usa `install.sh --from`): `install.sh` (copia), `crewdeck-<crdver>-<os>-<arch>.tar.gz` (binario `crewdeck` + `NOTICE`; el repo aún no tiene `LICENSE`, A decidir), `SHA256SUMS` de esos binarios, y `core/linux/` + `core/macos/`.

### 12.3 `manifest.json`

```json
{
  "format": 1,
  "name": "mole",
  "version": "0.8.0-cd1",
  "os": "linux",
  "arch": "aarch64",
  "mole": {
    "upstream": "https://github.com/tw93/Mole",
    "version": "0.8.0",
    "ref": "V0.8.0-linux",
    "commit": "ad94984393f328100a1f9ba7dcb0d1dcdcd44782",
    "tagged": true
  },
  "build_rev": 1,
  "patches": [
    { "name": "0001-no-sudo.patch", "sha256": "…" }
  ],
  "schema_compat": { "min": 1, "max": null },
  "min_crewdeck": "0.1.0",
  "archive": { "name": "mole-0.8.0-cd1-linux-aarch64.tar.gz", "sha256": "…", "size": 4180000 },
  "root": "mole-0.8.0-cd1-linux-aarch64",
  "entrypoint": "mo",
  "files": [
    { "path": "mo", "sha256": "…", "mode": "755" },
    { "path": "bin/status-go", "sha256": "…", "mode": "755" }
  ],
  "source": { "name": "mole-0.8.0-cd1-src.tar.gz", "sha256": "…" },
  "license": "GPL-3.0",
  "built_with": {
    "go": "go1.26.10",
    "image": "golang:1.26.10-bookworm@sha256:…",
    "script": "scripts/build-mole.sh",
    "crewdeck_commit": null
  },
  "built_at": "2026-12-01T10:00:00Z"
}
```

Reglas: `files` lista **todos** los ficheros del árbol con ruta relativa a `root` (sin `.crewdeck-manifest.json`, que añade `crewdeck` al instalar). `schema_compat.min` = `SCHEMA_VERSION` del repo al empaquetar (`grep` de `core/src/contract.rs`); `max` = `null` salvo que una persona sepa que el paquete no vale para contratos posteriores. `min_crewdeck` = versión del workspace al empaquetar (el mapeo con el que se probó). `crewdeck_commit` = `null` sin A-04. Un campo desconocido se ignora; un `format` distinto de 1 se rechaza con `core_incompatible`.

### 12.4 `index.json` y orígenes

```json
{ "format": 1, "os": "linux", "version": "0.8.0-cd1",
  "packages": [ { "arch": "aarch64", "manifest": "mole-0.8.0-cd1-linux-aarch64.manifest.json" },
                { "arch": "x86_64",  "manifest": "mole-0.8.0-cd1-linux-x86_64.manifest.json" } ] }
```

Orden de origen (P-17): `--from` > `core_source` de `config.toml` > origen por defecto compilado. Formas:

| Forma | Ejemplo | Cómo se lee |
|---|---|---|
| Carpeta o `file://` | `/media/usb/dist/core/linux/` | `index.json`, `SHA256SUMS` y piezas desde disco |
| `https://` | `https://ejemplo/crewdeck/core/linux/` | Igual por HTTP; `http://` solo hacia `localhost`, `127.0.0.1` o `[::1]` |
| `github:<dueño>/<repo>` | `github:<usuario>/crewdeck` | `GET <api>/repos/<dueño>/<repo>/releases?per_page=30`; elige la release no borrador con tag `core-<os>-<ver>` más nueva (o la de `--version`); baja sus assets por `GET <api>/repos/…/releases/assets/<id>` con `Accept: application/octet-stream` (H-38). `<api>` = `https://api.github.com` o `CREWDECK_GITHUB_API` |

Orden de versiones: versión de Mole (semver), luego sin tag después de con tag, luego `build_rev`, luego `built_at`. `update` sin `--version` instala la más nueva si es distinta de la instalada; si la del origen es **más antigua**, se niega salvo `--version <ver>` explícito (para volver atrás está `rollback`).

**Excepción a la regla 5 (`core status`, `doctor --online`):** para no pasar de 2 peticiones (límite de 60/h de la API de GitHub sin token, H-38), la versión «más nueva» se lee de `index.json` y del manifiesto **sin** contrastarlos con `SHA256SUMS` ni con la firma. Es un dato **no verificado** y solo informativo (`available`); nada se instala ni se ejecuta con él, y `core update` lo vuelve a leer y a verificar entero (12.6).

### 12.11 Origen oficial `github:tw93/Mole` y parches en el cliente (U1, P-19)

Desde U1 el origen por defecto en **macOS** es `github:tw93/Mole`: `crewdeck core update` baja la última release oficial de Mole y le aplica **en esa máquina** la serie de parches de Crewdeck. El paquete propio firmado (12.2 a 12.6) sigue existiendo como origen alternativo (ver «Cuándo usar cada uno»). En Linux no cambia nada: la release oficial no trae binarios Linux y `github:tw93/Mole` allí es `core_package_not_found` («en Linux usa el paquete propio»).

**Origen.** Orden de siempre (`--from` > `core_source` de `config.toml` > por defecto); el valor por defecto en macOS es `github:tw93/Mole` (en los demás sistemas, el compilado con `CREWDECK_DEFAULT_SOURCE`). `github:tw93/Mole` (sin importar mayúsculas) es el único origen que activa este camino. `<api>` = `https://api.github.com` o `CREWDECK_GITHUB_API` (pruebas).

**Qué baja** (solo macOS, `arch` = `arm64` o `amd64` según `aarch64`/`x86_64`):

| Pieza | Cómo | Verificación |
|---|---|---|
| Lista de releases | `GET <api>/repos/tw93/Mole/releases?per_page=30`; elige la más nueva estable (no borrador ni prerelease) con tag exacto `V<x>.<y>.<z>` (se ignoran `-linux`, `-windows`); con `--version V1.75.0` (o `1.75.0`) elige ese tag | Una sola petición también en `core status` y `core update --check` |
| `SHA256SUMS` | asset de la release | Fuente de los hashes de los binarios (no está firmado: TLS) |
| `binaries-darwin-<arch>.tar.gz` | asset; contiene solo `analyze-darwin-<arch>` y `status-darwin-<arch>` | SHA256 contra `SHA256SUMS`; cualquier otra entrada, enlace o ruta con `..` → `core_integrity_failed` |
| zip del código | `GET <api>/repos/tw93/Mole/zipball/<tag>` (redirige a codeload) | El zip no figura en `SHA256SUMS`: se ancla al **commit** (comentario del zip, 40 hex) que `series.json` registra en `tested` para ese tag (si no coincide: tag movido, aborta); se comprueba que `VERSION=` del script `mole` es la del tag; su SHA256 queda en el manifiesto |

Límites: zip 64 MB comprimido y 256 MB descomprimido, 20 000 entradas; tar de binarios 64 MB y 16 entradas. Del zip solo se extraen `mole`, `mo`, `LICENSE`, `bin/`, `lib/` y `tests/` (los parches tocan algún `tests/*.bats`); rutas con `enclosed_name` (sin absolutas ni `..`), nunca se crea un enlace (un enlace simbólico dentro de lo que se instala es `core_integrity_failed`; los de fuera, como `.agents/skills/`, se ignoran sin tocarlos).

**Parches.** La serie vive en el repo, en `patches/macos/` (`0001-no-self-update.patch`, `0002-json-events.patch` y `series.json`) y se embebe en el binario con `include_bytes!`, así que funciona sin el repo. `series.json`:

```json
{ "format": 1, "os": "macos", "level": 1, "min_crewdeck": "0.1.0", "max_fuzz": 1,
  "tested": [ { "tag": "V1.75.0", "commit": "9c8d45cf…" } ],
  "patches": [ { "name": "0001-no-self-update.patch", "covers": "P-18 …", "contract": "…" } ] }
```

`level` es el `N` de `cd<N>`; sube cuando cambia algún parche sin cambiar Mole. `tested` son las versiones contra las que se probó y su commit. Orden y metadatos (qué cubre cada parche y qué contrato v1 sostiene) están ahí. Los parches de `patches/macos/` son **idénticos** a `vendor/patches/macos/` (los que `build-mole.sh` aplica al paquete propio); un test lo comprueba. Solo hay serie para macOS: los parches de Linux tocan Go y shell y se siguen aplicando al compilar el paquete propio.

Se aplican en este orden con `patch -p1 -N -f --no-backup-if-mismatch -F<max_fuzz>` sobre una copia en `.staging/`. Se admite desplazamiento de líneas (lo normal entre versiones) y fuzz solo hasta `max_fuzz` (1; el valor por defecto de `patch` es 2, que acepta contextos que ya no significan lo mismo). Si un parche no aplica → `core_incompatible` con el nombre del parche, la versión de Mole y el rechazo de `patch`; nada se instala, `current` y `previous` quedan como estaban y el CLI y la app siguen con la versión parcheada anterior. **Nunca se ejecuta ni se instala un Mole sin parchear.** El comando del mantenedor es `scripts/update-mole.sh patches [<tag>]` (reproduce el conflicto en `target/update-mole/patches-<tag>/` y explica cómo regenerar el parche).

**Árbol instalado.** Igual que el paquete propio de macOS: `mole`, `mo`, `bin/` (los `*.sh` del zip y los dos binarios oficiales renombrados `bin/analyze-go` y `bin/status-go`, sin tocar), `lib/`, `LICENSE`, `CREWDECK-NOTICE.md` y `.crewdeck-manifest.json`; modos 644 o 755. (Con V1.75.0, `mole`, `mo`, `lib/`, `bin/*.sh` y `LICENSE` salen **idénticos byte a byte** a los del paquete propio `1.75.0-cd1`; solo cambian los binarios Go, que aquí son los oficiales.)

**Versión.** `<versión de Mole>-cd<N>` en el nombre del árbol y en `version` (`1.75.0-cd1`; el `+` no vale en nombres de directorio); en pantalla (`core status`, `core update`, mensajes) se muestra `1.75.0+cd1`. El orden es el de siempre (12.4) con `N` = `build_rev`; `update` sin `--version` no baja a una versión más antigua que la instalada, y con la misma versión y nivel dice `already_current` (con `--reinstall` se vuelve a construir desde la release oficial, p. ej. para pasar de un paquete propio `1.75.0-cd1` al construido en esa máquina; el árbol de igual nombre se sustituye solo tras pasar la prueba de humo).

**Manifiesto.** Es un `manifest.json` normal (12.3) construido en la máquina: `mole` (versión, `ref` = tag, `commit` del zip), `build_rev` = nivel, `patches` con el SHA256 de cada parche aplicado, `archive` = el zip (nombre `Mole-<tag>-source.zip`, SHA256, tamaño), `files` de todo el árbol, `built_at` = hora de instalación y, además, `upstream`: `{ "source": "github:tw93/Mole", "tag", "patch_level", "patched_by" (versión de crewdeck), "assets": [ { "name", "sha256", "size", "listed" } ] }` (`listed` = figura en `SHA256SUMS`). Campo opcional: los paquetes propios no lo llevan.

**Tag no probado.** Si el tag no está en `tested` (`series.json`), el zip del código no se puede anclar a un commit y solo lo protegen TLS y el `SHA256SUMS` del mismo release: `core update` se niega (`core_incompatible`, salida 6, «tag no probado: X; origen GitHub por TLS sin verificación de código; usa --allow-untested-tag X o espera a que se pruebe») sin descargar el código. `core update --allow-untested-tag <tag>` (solo CLI, solo ese tag) lo permite y la prueba de humo corre aislada: `HOME` de scratch, `sudo` falso y, en macOS, `sandbox-exec` con `(deny network*)`; no es un contenedor (los ficheros del usuario fuera de `HOME` siguen accesibles; en macOS `sandbox-exec` no ejecuta binarios setuid, p. ej. `ps`, y `mo status` degrada con salida 0). Detalle y límites: `docs/update-mole.md`.

**Prueba de humo.** La de 12.8 (`version`, `status_json`, `analyze_json`, `sudo_blocked`, `update_guard`) más `clean_json`: `mo clean --dry-run --json` con `HOME` de scratch sale con el emisor v1 (`emitter_version`, `command: clean`, `mode: preview`) y cumple el mapeo `ActionReport`. En macOS Mole sondea `sudo -n …` al preparar `clean`: esos sondeos (`-n`, no preguntan ni escalan, el falso sale con 1) se admiten; cualquier otra llamada a `sudo` falla la prueba. Si falla, aborta sin tocar lo instalado. `core rollback` usa la prueba de 12.8 sin `clean_json`.

**Contrato.** `Installed.origin` (`"github:tw93/Mole"`; ausente en paquetes propios), `Smoke.clean_json` (`true` en este origen; ausente si no se probó). `signature` = `unsigned` (la release oficial no tiene firma minisign; `doctor core_signature` lo da por bueno con detalle de tag, SHA256 y nivel de parches, sin `warn`). `core update --check` (solo lectura, una petición) devuelve el `core_status` con `available` rellenado.

**Cuándo usar cada origen.**

| Origen | Cuándo | Qué hace |
|---|---|---|
| `github:tw93/Mole` (por defecto en macOS) | Uso normal con red | Última release oficial + parches en el cliente, SHA256 de los binarios, prueba de humo, sin firma minisign |
| Paquete propio (`--from <carpeta\|URL>`, `core_source`, `github:<dueño>/crewdeck`; `install.sh --from`) | Sin red o red restringida, máquina sin `patch`, mini PC Linux, versión probada y firmada por el mantenedor, o cuando un parche aún no aplica a la última release | Mole parcheado ya compilado, firma minisign si hay clave, instalación idéntica entre máquinas |

**Errores.** Sin red o API caída → `core_source_unavailable`; límite de 60 peticiones/hora sin token → `core_source_unavailable` con la hora de reinicio (token: 12.5; este camino hace 1 petición en `status`/`--check` y unas 4 en `update`); release o binarios de esta arquitectura ausentes, o Linux → `core_package_not_found`; hash, tag movido, archivo inseguro, tar o zip raros → `core_integrity_failed`; parche que no aplica, `patch` ausente o tag no probado sin `--allow-untested-tag` → `core_incompatible`; prueba de humo → `core_smoke_failed`. En todos, sin cambios en `<datos>` (el `.staging/` se borra).

**Primera instalación.** Pasa por el mismo camino y las mismas comprobaciones: tras instalar `crewdeck`, `crewdeck core update` (macOS, sin `--from`) instala el Mole oficial **ya parcheado**; `install.sh --official-mole` hace exactamente eso (por defecto `install.sh --from <dist>` sigue instalando el paquete propio). La app, al detectar que no hay Mole, debe lanzar `crewdeck core update` sin `--from`.
