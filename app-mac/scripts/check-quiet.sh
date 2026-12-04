#!/usr/bin/env bash
# check-quiet.sh: mide cuántas ventanas del proceso (y sus hijos) llegan a ser visibles en alguna pantalla
# mientras corren las pruebas y las herramientas de captura. Falla si hay alguna (uso responsable de pantalla).
#
#   scripts/check-quiet.sh [tests|snapshots|scene|all]     (por defecto all)
#   SWIFT_SCRATCH_PATH  carpeta de compilación propia.
# El vigilante (window-watch.swift) consulta CGWindowListCopyWindowInfo cada 100 ms. No abre ventanas ni pide permisos.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
what="${1:-all}"
work="$(mktemp -d "${TMPDIR:-/tmp}/crewdeck-quiet.XXXXXX")"
trap 'rm -rf "$work"' EXIT
scratch=()
[ -z "${SWIFT_SCRATCH_PATH:-}" ] || scratch=(--scratch-path "$SWIFT_SCRATCH_PATH")

swiftc -O scripts/window-watch.swift -o "$work/window-watch" 2>"$work/swiftc.log" \
    || { cat "$work/swiftc.log" >&2; echo "check-quiet: no compila el vigilante" >&2; exit 1; }

# Compila antes de vigilar: la compilación no abre ventanas y alargaría la medición.
swift build "${scratch[@]+"${scratch[@]}"}" --product CrewdeckSnapshots >"$work/build.log" 2>&1 \
    && swift build "${scratch[@]+"${scratch[@]}"}" --product CrewdeckScene >>"$work/build.log" 2>&1 \
    || { cat "$work/build.log" >&2; exit 1; }
bin="$(swift build "${scratch[@]+"${scratch[@]}"}" --show-bin-path)"

fail=0
watch() { # watch <nombre> <comando…>
    local name="$1"
    shift
    "$@" >"$work/${name//[^a-z0-9]/_}.log" 2>&1 &
    local pid=$!
    "$work/window-watch" "$pid" >"$work/${name//[^a-z0-9]/_}.watch" &
    local watcher=$!
    wait "$pid"
    local code=$?
    wait "$watcher"
    local quiet=$?
    echo "== $name: la orden terminó con $code"
    cat "$work/${name//[^a-z0-9]/_}.watch"
    [ "$code" -eq 0 ] || { tail -20 "$work/${name//[^a-z0-9]/_}.log"; fail=1; }
    [ "$quiet" -eq 0 ] || fail=1
}

case "$what" in tests | all) watch tests scripts/swift-test.sh ;; esac
if [ "$what" = snapshots ] || [ "$what" = all ]; then
    # Sin bandera (ImageRenderer) y los modos que montan una NSWindow.
    for mode in "" --ventana-real --mayordomo --agentes; do
        watch "snapshots${mode:- (por defecto)}" "$bin/CrewdeckSnapshots" --out "$work/snaps" ${mode:+"$mode"}
    done
fi
case "$what" in scene | all) watch scene "$bin/CrewdeckScene" --out "$work/scene" ;; esac

if [ "$fail" -eq 0 ]; then
    echo "check-quiet: OK, 0 ventanas visibles"
else
    echo "check-quiet: FALLO (ventanas visibles o una orden falló)" >&2
fi
exit "$fail"
