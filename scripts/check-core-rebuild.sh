#!/usr/bin/env bash
# check-core-rebuild.sh <dist/core/<so>>: reconstruye los binarios Go desde la fuente
# correspondiente (mole-<ver>-src.tar.gz, 12.7) SIN red y comprueba que son identicos
# bit a bit a los del paquete. Sigue las ordenes de BUILD.md de la propia fuente.
# Salida: 0 identicos; 1 distintos; 2 uso.
set -euo pipefail

dir="${1:-}"
[ -d "$dir" ] || {
    echo "uso: $0 <dist/core/<so>>" >&2
    exit 2
}
dir="$(cd "$dir" && pwd -P)"
src="$(ls "$dir"/mole-*-src.tar.gz)"
work="$(mktemp -d "${TMPDIR:-/tmp}/core-rebuild.XXXXXX")"
tar -xzf "$src" -C "$work"
root="$(ls -d "$work"/mole-*-src)"
cd "$root"
image="$(sed -n 's/^Imagen y toolchain: `\([^`]*\)`.*/\1/p' BUILD.md)"
[ -n "$image" ] || {
    echo "BUILD.md sin imagen" >&2
    exit 2
}
cp -R mole work
cp -R vendor work/vendor
docker run --rm --network none -v "$PWD/work":/w -v "$PWD/patches":/patches:ro \
    -v "$PWD/rebuild.sh":/rebuild.sh:ro -e GOTOOLCHAIN=local -e GOCACHE=/tmp/gocache -e HOME=/tmp \
    -e CGO_ENABLED=0 "$image" bash /rebuild.sh | LC_ALL=C sort -k2 > "$work/got.txt"
grep -E '^[0-9a-f]{64}  ' BUILD.md | LC_ALL=C sort -k2 > "$work/want.txt"
echo "--- reconstruido (sin red) ---"
cat "$work/got.txt"
if [ -s "$work/got.txt" ] && diff -u "$work/want.txt" "$work/got.txt"; then
    echo "IDENTICOS: $(wc -l < "$work/got.txt" | tr -d ' ') binarios coinciden con BUILD.md y con el paquete"
    exit 0
fi
echo "DISTINTOS: ver diff (area: $work)" >&2
exit 1
