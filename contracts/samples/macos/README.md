# Muestras de Mole para macOS (`V1.75.0`, commit `9c8d45cfa256`)

Generadas el 02-12-2026 en un MacBook Pro (Apple M4, macOS 26.6.2) con el árbol reubicado
`…/Crewdeck.app/Contents/Resources/mole/` (copia de `mole`, `mo`, `bin/`, `lib/` más `bin/analyze-go` y
`bin/status-go` compilados en Docker; ver `docs/recon/mole-macos.md`). Las muestras son el estado **real** de ese Mac en ese
momento: no son deterministas (procesos, memoria, caches, apps abiertas, VPN, carga).

## Convención de nombres

`<comando>.<modo>.<flujo>` con `modo` = `notty` o `tty` y `flujo` = `stdout`, `stderr`, `exit`.

| Prefijo | Comando |
|---|---|
| `status-json` | `mo status --json` |
| `analyze-json-downloads` | `mo analyze --json ~/Downloads` (nombres de fichero anonimizados, ver abajo) |
| `analyze-json` | `mo analyze --json` (sin ruta) |
| `history-json` | `mo history --json` (vacío: `MO_NO_OPLOG=1` no registra nada) |
| `uninstall-list` | `mo uninstall --list` (primera ejecución: caché de tamaños en frío, `size: "--"`) |
| `uninstall-list-warm` | igual, segunda ejecución sin TTY (tamaños ya cacheados) |
| `clean-dry-run` | `mo clean --dry-run` con el tope de 300 s de la ficha: **cortado** (código 142, `SIGALRM`) |
| `clean-dry-run-full` | `mo clean --dry-run` con tope de 1800 s: terminó (código 0, 8–9 min) |
| `optimize-dry-run` | `mo optimize --dry-run` |
| `installer-dry-run` | `mo installer --dry-run` |
| `uninstall-dry-run` | `mo uninstall --dry-run` (sin app) |
| `uninstall-dry-run-app` | `mo uninstall --dry-run "icns creator"` |
| `nosudo/…` | las cuatro `--dry-run` con `PATH=/tmp/nosudo:$PATH` (sudo falso de P-08) |
| `clean-list.head.txt` | primeras 45 líneas de `~/.config/mole/clean-list.txt`, que `mo clean --dry-run` escribe en el home |

Todas con `MO_NO_OPLOG=1`, `cwd=$HOME` y `perl alarm.pl` (equivale a `perl -e 'alarm 300; exec @ARGV'`; `ALARM_SECS` la cambia).

## Cómo leer los modos

- `notty`: `</dev/null`, stdout y stderr a ficheros distintos. `stderr` y `exit` son los reales del proceso.
- `tty`: `script -q /dev/null …` con stdin `/dev/null`. **Un pty junta stdout y stderr en un solo flujo** (`*.tty.stdout`);
  el código de salida real va en `*.tty.exit` (lo escribe el envoltorio dentro del pty). `*.tty.script-stderr` solo trae el
  código de `script`. Al principio de cada `*.tty.stdout` aparecen `^D^H^H` (eco de `script` al leer EOF) y, a veces, consultas
  de terminal (`ESC ] 11 ; ? ESC \` y `ESC [ 6 n`): son ruido del pty, no de Mole.
- Código `142` = `SIGALRM`: el comando esperaba teclas (TUI interactiva: `installer`, `uninstall`) o superó el tope.

## Revisión de datos sensibles

- **Secretos:** ninguno. Se buscaron `ghp_`, `AKIA…`, `eyJ…`, claves privadas, `password`, `secret`, `token`, `api_key`,
  correos y direcciones MAC: sin coincidencias.
- **Anonimizado:** en `analyze-json-downloads.*` se sustituyeron los nombres de las 19 carpetas y ficheros de `~/Downloads`
  (`carpeta-NN`, `fichero-NN.<ext>`; estructura, tamaños, orden y fechas intactos; `.DS_Store`, `.localized` y `.htaccess` se
  dejan). Había nombres personales (p. ej. un documento con un identificador personal en el nombre).
- **Anonimizado con `scripts/anonymize-samples.sh` (R26):** usuario en rutas (`/Users/user/…`), nombre de host
  (`host.example`) e IP privada de la LAN (`192.0.2.10`). Úsalo (`--check` para solo comprobar) con cada muestra nueva.
- **Conservados, no personales:** inventario de apps genéricas en `uninstall-list*`, nombres de instaladores en
  `installer-dry-run*`, nombres de procesos en `status-json.*` y rutas de cachés en `clean-*`.
- Los `*.tty.stdout` cortados por `SIGALRM` incluyen una línea de bash con la ruta del scratch de la tarjeta
  (`…/workspaces/t_a114173f/build/tty_inner.sh`); no es sensible.
