#!/usr/bin/env bash
# build-app.sh: compila crewdeck (Rust) y la app (SwiftPM) y deja dist/app/Crewdeck.app firmado ad hoc.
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
cp "$APP_DIR/Resources/LICENSE-NOTICE.txt" "$REPO/LICENSE" "$OUT/Contents/Resources/"
sed "s/@VERSION@/$version/g" "$APP_DIR/Resources/Info.plist.in" > "$OUT/Contents/Info.plist"
plutil -lint "$OUT/Contents/Info.plist"

# --- icono (3.2): vista SwiftUI `AppIconView` → PNG 1024 con brillo → .iconset (sips) → .icns (iconutil)
echo "== icono"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
CREWDECK_RESOURCES="$OUT/Contents/Resources" "$bin_path/CrewdeckSnapshots" --icon "$work/icon-1024.png"
[ "$(sips -g pixelWidth "$work/icon-1024.png" | awk '/pixelWidth/ {print $2}')" = 1024 ] \
    || { echo "build-app: el icono no mide 1024 px" >&2; exit 1; }
iconset="$work/AppIcon.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$work/icon-1024.png" --out "$iconset/icon_${size}x${size}.png" > /dev/null
    sips -z "$((size * 2))" "$((size * 2))" "$work/icon-1024.png" --out "$iconset/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil -c icns "$iconset" -o "$OUT/Contents/Resources/AppIcon.icns"

# --- firma ad hoc: primero el ayudante, después el bundle
echo "== firma"
codesign --force -s - "$OUT/Contents/Helpers/crewdeck"
codesign --force -s - "$OUT"
codesign --verify --strict --verbose=2 "$OUT"
echo "listo: $OUT"
