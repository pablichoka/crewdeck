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
