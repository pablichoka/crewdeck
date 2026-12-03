#!/usr/bin/env bash
# swift-test.sh: swift test con swift-testing de las Command Line Tools (sin Xcode no hay XCTest ni
# Testing en la ruta por defecto). Si hay Xcode completo, `swift test` sin flags.
#
#   scripts/swift-test.sh [argumentos de swift test…]
#   SWIFT_SCRATCH_PATH  carpeta de compilación propia (para dos tarjetas Swift en paralelo).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
args=()
if [ -n "${SWIFT_SCRATCH_PATH:-}" ]; then args+=(--scratch-path "$SWIFT_SCRATCH_PATH"); fi

dev="$(xcode-select -p)"
if [ "$dev" = /Library/Developer/CommandLineTools ]; then
    f="$dev/Library/Developer/Frameworks"
    l="$dev/Library/Developer/usr/lib"
    exec swift test "${args[@]+"${args[@]}"}" \
        -Xswiftc -F -Xswiftc "$f" -Xlinker -F -Xlinker "$f" \
        -Xlinker -rpath -Xlinker "$f" -Xlinker -rpath -Xlinker "$l" "$@"
fi
exec swift test "${args[@]+"${args[@]}"}" "$@"
