#!/usr/bin/env bash
# build-app.sh: compila crewdeck (Rust) y la app (SwiftPM) y deja dist/app/Crewdeck.app firmado (identidad local estable o, con aviso, ad hoc).
#
#   scripts/build-app.sh
#
#   CARGO_TARGET_DIR    destino de cargo (por defecto <repo>/target).
#   SWIFT_SCRATCH_PATH  carpeta de compilación de SwiftPM (por defecto app-mac/.build).
# No copia la app a ninguna carpeta del usuario (D-C2). Sin Xcode: icono con ImageRenderer + sips + iconutil.
set -euo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
APP_DIR="$(cd "$SELF/.." && pwd -P)"
REPO="$(cd "$APP_DIR/.." && pwd -P)"
export PATH="$HOME/.cargo/bin:$PATH"
swift_args=(-c release)
if [ -n "${SWIFT_SCRATCH_PATH:-}" ]; then swift_args+=(--scratch-path "$SWIFT_SCRATCH_PATH"); fi

version="$(sed -n '/^\[workspace.package\]/,/^\[/{s/^version *= *"\(.*\)"/\1/p;}' "$REPO/Cargo.toml" | head -n 1)"
[ -n "$version" ] || { echo "build-app: no encuentro la versión en Cargo.toml" >&2; exit 1; }

echo "== crewdeck $version (cargo build --release)"
(cd "$REPO" && cargo build --release -p crewdeck-cli --locked)
crewdeck_bin="${CARGO_TARGET_DIR:-$REPO/target}/release/crewdeck"

echo "== app (swift build -c release)"
cd "$APP_DIR"
swift build "${swift_args[@]}"
bin_path="$(swift build "${swift_args[@]}" --show-bin-path)"

OUT="$REPO/dist/app/Crewdeck.app"
echo "== bundle $OUT"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Helpers" "$OUT/Contents/Resources"
cp "$bin_path/Crewdeck" "$OUT/Contents/MacOS/Crewdeck"
cp "$crewdeck_bin" "$OUT/Contents/Helpers/crewdeck"
cp -R "$APP_DIR/Resources/Fonts" "$APP_DIR/Resources/Monigotes" "$OUT/Contents/Resources/"
rm -f "$OUT/Contents/Resources/Monigotes/.gitkeep"
rm -r "$OUT/Contents/Resources/Monigotes/src"
cp "$APP_DIR/Resources/LICENSE-NOTICE.txt" "$REPO/LICENSE" "$OUT/Contents/Resources/"
sed "s/@VERSION@/$version/g" "$APP_DIR/Resources/Info.plist.in" > "$OUT/Contents/Info.plist"
plutil -lint "$OUT/Contents/Info.plist"

# --- icono (3.2): C vectorial de cristal (AppIconView). AppIcon.icns y icono-1024.png salen de gen-icon.sh y van
# versionados; --check valida el PNG (1024, esquinas transparentes, sin colores de puntos) y las 10 tallas del .icns.
echo "== icono"
"$SELF/gen-icon.sh" --check
cp "$APP_DIR/Resources/Icon/AppIcon.icns" "$OUT/Contents/Resources/AppIcon.icns"
cp -R "$APP_DIR/Resources/Icon" "$OUT/Contents/Resources/"
[ "$(sips -g pixelWidth "$OUT/Contents/Resources/Icon/icono-1024.png" | awk '/pixelWidth/ {print $2}')" = 1024 ] \
    || { echo "build-app: el icono no mide 1024 px" >&2; exit 1; }

# --- firma: primero el ayudante, después el bundle.
# Con firma ad hoc (`-s -`) la identidad del código es su cdhash y cambia en cada compilación: macOS (TCC) olvida
# el Acceso Completo al Disco. Con la identidad local «Crewdeck Local Signing» el requisito designado es
# «identificador + certificado» y no depende del cdhash (docs/signing.md; se crea con scripts/make-signing-identity.sh).
echo "== firma"
identity_name="${CREWDECK_SIGN_IDENTITY:-Crewdeck Local Signing}"
bundle_id="$(plutil -extract CFBundleIdentifier raw "$OUT/Contents/Info.plist")"
helper_id="$bundle_id.helper"

# Solo pruebas: un llavero de scratch (CREWDECK_SIGN_KEYCHAIN) se añade un momento a la lista de búsqueda y se
# quita al terminar; `codesign` no encuentra identidades fuera de ella.
orig_keychains=""
if [ -n "${CREWDECK_SIGN_KEYCHAIN:-}" ]; then
    orig_keychains="$(security list-keychains -d user | tr -d '"')"
    # shellcheck disable=SC2086
    trap 'security list-keychains -d user -s $orig_keychains' EXIT
    # shellcheck disable=SC2086
    security list-keychains -d user -s "$CREWDECK_SIGN_KEYCHAIN" $orig_keychains
fi

# `find-identity -v` solo lista identidades válidas (certificado de confianza para firma de código).
sha1="$(security find-identity -v -p codesigning | awk -v n="\"$identity_name\"" 'index($0, n) {print $2; exit}')"
if [ -n "$sha1" ]; then
    echo "identidad: $identity_name ($sha1)"
    dr() { printf 'designated => identifier "%s" and certificate leaf = H"%s"' "$1" "$sha1"; }
    codesign --force -s "$sha1" -i "$helper_id" -r="$(dr "$helper_id")" "$OUT/Contents/Helpers/crewdeck"
    codesign --force -s "$sha1" -i "$bundle_id" -r="$(dr "$bundle_id")" "$OUT"
    requirement="$(codesign -dr - "$OUT" 2>&1 | sed -n 's/^designated => //p')"
    echo "requisito designado: $requirement"
    case "$requirement" in
        *cdhash*) echo "build-app: el requisito designado depende del cdhash; TCC lo olvidaría en cada compilación" >&2; exit 1 ;;
    esac
else
    if [ "${CREWDECK_REQUIRE_SIGNING:-0}" = 1 ]; then
        echo "build-app: no hay identidad de firma '${identity_name}' y CREWDECK_REQUIRE_SIGNING=1" >&2
        exit 1
    fi
    {
        echo "AVISO: no hay identidad de firma '${identity_name}': se firma AD HOC."
        echo "       macOS olvidará el Acceso Completo al Disco en CADA compilación."
        echo "       Crea la identidad una vez con app-mac/scripts/make-signing-identity.sh (ver docs/signing.md)."
    } >&2
    codesign --force -s - "$OUT/Contents/Helpers/crewdeck"
    codesign --force -s - "$OUT"
fi
codesign --verify --strict --verbose=2 "$OUT"
echo "listo: $OUT"
