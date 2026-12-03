#!/usr/bin/env bash
# gen-fixtures.sh: genera Tests/Fixtures/crewdeck/{macos,linux,linux-arch}/*.json con la salida real de
# `crewdeck --json` sobre un `mo` falso que devuelve contracts/samples (I-14).
#
#   scripts/gen-fixtures.sh [--only macos|linux]
#
#   CARGO_TARGET_DIR  destino de cargo (por defecto <repo>/target/app-fixtures; Linux usa <destino>-linux).
#   FIXTURES_OUT      carpeta de salida (por defecto app-mac/Tests/Fixtures/crewdeck).
#   Linux se compila y se ejecuta en Docker (rust:1-bookworm): la salida depende del SO del binario.
# Cada <nombre>.json lleva al lado <nombre>.exit con el código de salida de crewdeck.
set -euo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
APP="$(cd "$SELF/.." && pwd -P)"
REPO="$(cd "$APP/.." && pwd -P)"
export PATH="$HOME/.cargo/bin:$PATH"
TARGET="${CARGO_TARGET_DIR:-$REPO/target/app-fixtures}"
OUT="${FIXTURES_OUT:-$APP/Tests/Fixtures/crewdeck}"
ONLY=""
[ "${1:-}" = "--only" ] && ONLY="${2:-}"

# generate <carpeta de salida> <os> <muestras> <binario crewdeck>
generate() {
    local out="$1" os="$2" samples="$3" bin="$4" work
    work="/tmp/crewdeck-fixtures"  # ruta fija: aparece en `doctor` y no debe cambiar entre ejecuciones
    mkdir -p "$out" "$work/home" "$work/xdg-vacio" "$work/analyze"
    cp "$SELF/fake-mo.sh" "$work/mo"; local fake="$work/mo"
    # run <nombre> <args de crewdeck…>: guarda el JSON de stdout y el código de salida.
    run() {
        local name="$1" code=0
        shift
        env -i PATH="$PATH" HOME="$work/home" XDG_DATA_HOME="$work/xdg-vacio" MO_NO_OPLOG=1 \
            CREWDECK_MOLE="${MOLE_OVERRIDE:-$fake}" FAKE_MO_OS="${OS_OVERRIDE:-$os}" FAKE_MO_SAMPLES="$samples" \
            "$bin" --json "$@" > "$out/$name.json" 2> /dev/null < /dev/null || code=$?
        echo "$code" > "$out/$name.exit"
        echo "  $(basename "$out")/$name.json (salida $code)"
    }
    run status status
    run analyze analyze "$work/analyze"
    run clean clean
    run optimize optimize
    run software software
    OS_OVERRIDE=fail run error-backend-failed status
    MOLE_OVERRIDE="/no-existe/mo" run error-backend-unavailable status
    run doctor doctor
    run core-status core status --offline
    if [ "$os" = linux ]; then
        run clean-applied clean --apply
        run optimize-applied optimize --apply
    else
        run error-unsupported software --apply app:x
    fi
    rm -rf "$work"
}

if [ "${GEN_IN_DOCKER:-}" = 1 ]; then
    # Dentro del contenedor: /src = repo (solo lectura), /out = salida.
    cargo build -p crewdeck-cli --locked
    for set in debian-arm64:linux arch-amd64:linux-arch; do
        generate "/out/${set#*:}" linux "/src/contracts/samples/linux/${set%%:*}" "$CARGO_TARGET_DIR/debug/crewdeck"
    done
    exit 0
fi

if [ "$ONLY" != linux ]; then
    echo "macOS (nativo)"
    (cd "$REPO" && CARGO_TARGET_DIR="$TARGET" cargo build -p crewdeck-cli --locked)
    generate "$OUT/macos" macos "$REPO/contracts/samples/macos" "$TARGET/debug/crewdeck"
fi
if [ "$ONLY" != macos ]; then
    echo "Linux (Docker rust:1-bookworm)"
    command -v docker > /dev/null || { echo "gen-fixtures: falta Docker para Linux" >&2; exit 2; }
    mkdir -p "$OUT" "$TARGET-linux" "$TARGET-linux-cargo"
    # Como usuario normal: como root, crewdeck devuelve `run_as_root` (P-10).
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e CARGO_HOME=/cargo-home \
        -v "$REPO:/src:ro" -v "$OUT:/out" -v "$TARGET-linux:/target" -v "$TARGET-linux-cargo:/cargo-home" \
        -e GEN_IN_DOCKER=1 -e CARGO_TARGET_DIR=/target -e FIXTURES_OUT=/out \
        -w /src "${CREWDECK_RUST_IMAGE:-rust:1-bookworm}" bash app-mac/scripts/gen-fixtures.sh
fi
