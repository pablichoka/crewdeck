# tools/gen_filetypes

Genera `core/data/filetypes.toml` (extensión, extensión compuesta y nombre exacto → categoría) para
`core/src/filetype.rs`. Corre en Docker; el Mac no necesita nada instalado.

```sh
tools/gen_filetypes/run.sh
```

- Descarga Linguist y shared-mime-info dentro de un contenedor `python:3-slim`, comprueba el SHA-256 de
  `sources.lock.json` y escribe el TOML sin fechas ni rutas: dos ejecuciones dan el mismo fichero.
- Precedencia por clave: tabla manual de `gen.py` (`SEED_*`) > shared-mime-info con tipo que no sea de
  texto > Linguist > shared-mime-info con tipo de texto. Las claves que chocan se listan por stderr.
- `core/data/filetypes.overrides.toml` no lo toca el generador y gana siempre. Las reglas por ruta (`[paths]`) y las exclusiones de `crewdeck filetypes coverage` (`[coverage_exclude]`) viven solo ahí: el generador no las produce.
- Para subir de versión una fuente: cambiar `version`, `url` y `sha256` en `sources.lock.json`, regenerar y
  revisar el diff y las licencias (`docs/recon/licencias.md`).
- `uti_dump.swift` (solo lectura, con el `swift` del Mac) sugiere categorías para extensiones sin
  clasificar; su salida no se commitea (licencia de Apple, ver `docs/recon/licencias.md`):
  `crewdeck filetypes coverage ~ | awk -F'\t' 'NF==2 {print $2}' | swift tools/gen_filetypes/uti_dump.swift`
