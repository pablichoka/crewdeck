#!/bin/bash
# run.sh: los 12 escenarios de 12.10 (aceptacion de R21) en Docker, debian:bookworm arm64, como usuario
# no root `u` con sudo NOPASSWD y el registrador de sudo de la seccion 4 del plan. Origenes locales en
# 127.0.0.1; claves minisign de PRUEBA (core/tests/fixtures/pkg/). Sin GitHub real.
#
#   tests/docker/core/run.sh --old <dir> --new <dir> --bin-key <dir> [--bin <dir>] [--out <fichero>]
#
#   --old      carpeta con core/linux/ del paquete 0.8.0-cd1 (scripts/build-mole.sh linux --package --out ...)
#   --new      carpeta con core/linux/ del paquete 0.8.0-g5727040-cd1 (build-mole.sh con un lock que fije
#              ref `linux` y commit 572704022a37eb99f3aea809400ec5cf566c6eec)
#   --bin-key  carpeta con crewdeck-<ver>-linux-aarch64.tar.gz y SHA256SUMS, compilado con
#              CREWDECK_CORE_PUBKEY = la clave publica de core/tests/fixtures/pkg/test.pub (la de prueba)
#   --bin      opcional: lo mismo SIN clave embebida (comprueba el modo «sin firma» y el aviso de doctor)
#   --out      transcripcion (ademas de la salida estandar)
#
# Salida: 0 si pasan todas las comprobaciones y /tmp/sudo.calls queda vacio; 1 si no; 2 uso.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
OLD="" NEW="" BINKEY="" BIN="" OUT=""
while [ $# -gt 0 ]; do
    case "$1" in
        --old) OLD="$2"; shift 2 ;;
        --new) NEW="$2"; shift 2 ;;
        --bin-key) BINKEY="$2"; shift 2 ;;
        --bin) BIN="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        -h | --help) sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "run.sh: opcion desconocida: $1" >&2; exit 2 ;;
    esac
done
[ -n "$OLD" ] && [ -n "$NEW" ] && [ -n "$BINKEY" ] || { echo "run.sh: faltan --old, --new o --bin-key (ver --help)" >&2; exit 2; }
for d in "$OLD/core/linux" "$NEW/core/linux" "$BINKEY"; do
    [ -d "$d" ] || { echo "run.sh: no existe $d" >&2; exit 2; }
done
docker info > /dev/null 2>&1 || { echo "run.sh: docker no esta disponible" >&2; exit 2; }

MOUNTS=(-v "$REPO":/src:ro -v "$(cd "$OLD" && pwd -P)":/art/old:ro -v "$(cd "$NEW" && pwd -P)":/art/new:ro -v "$(cd "$BINKEY" && pwd -P)":/art/bin-key:ro)
[ -z "$BIN" ] || MOUNTS+=(-v "$(cd "$BIN" && pwd -P)":/art/bin:ro)

run() { docker run --rm --platform linux/arm64 "${MOUNTS[@]}" debian:bookworm bash /src/tests/docker/core/inner.sh 2>&1; }
if [ -n "$OUT" ]; then
    set +e
    run | tee "$OUT"
    rc=${PIPESTATUS[0]}
    exit "$rc"
else
    run
fi
