#!/usr/bin/env bash
# gen-icon.sh: regenera el icono de la app (pegatina de la gorra, `AppIconView` + `Resources/Icon/app.svg`) sin Xcode.
#
#   scripts/gen-icon.sh            # escribe Resources/Icon/icono-1024.png y Resources/Icon/AppIcon.icns
#   scripts/gen-icon.sh --check    # no escribe: falla si el PNG versionado no es válido o el .icns no tiene todas las tallas
#
# Pipeline: CrewdeckSnapshots --icon (ImageRenderer, 1024 px @1x) -> comprobación (icon-check.py) -> sips (tallas) -> iconutil.
# El PNG no es bit a bit reproducible entre versiones de macOS: por eso `--check` valida propiedades, no hashes.
set -euo pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(dirname "$SELF")"
ICON_DIR="$APP_DIR/Resources/Icon"
PNG="$ICON_DIR/icono-1024.png"
ICNS="$ICON_DIR/AppIcon.icns"
# (nombre del fichero del iconset: lado en px)
SIZES="icon_16x16:16 icon_16x16@2x:32 icon_32x32:32 icon_32x32@2x:64 icon_128x128:128 icon_128x128@2x:256 icon_256x256:256 icon_256x256@2x:512 icon_512x512:512 icon_512x512@2x:1024"

check_icns() {
    local work; work="$(mktemp -d)"
    iconutil --convert iconset "$1" --output "$work/out.iconset"
    for entry in $SIZES; do
        local f="$work/out.iconset/${entry%%:*}.png" px="${entry##*:}"
        [ -f "$f" ] || { echo "gen-icon: falta ${entry%%:*}.png en el .icns" >&2; exit 1; }
        [ "$(sips -g pixelWidth "$f" | awk '/pixelWidth/ {print $2}')" = "$px" ] \
            || { echo "gen-icon: ${entry%%:*}.png no mide $px px" >&2; exit 1; }
    done
    rm -r "$work"
}

if [ "${1:-}" = "--check" ]; then
    python3 "$SELF/icon-check.py" "$PNG"
    check_icns "$ICNS"
    echo "icono al día: 10 tallas en AppIcon.icns"
    exit 0
fi

cd "$APP_DIR"
swift build --product CrewdeckSnapshots
BIN="$(swift build --product CrewdeckSnapshots --show-bin-path)/CrewdeckSnapshots"

work="$(mktemp -d)"
"$BIN" --icon "$work/icono-1024.png" > /dev/null
python3 "$SELF/icon-check.py" "$work/icono-1024.png"

mkdir -p "$ICON_DIR" "$work/AppIcon.iconset"
cp "$work/icono-1024.png" "$PNG"
for entry in $SIZES; do
    sips -z "${entry##*:}" "${entry##*:}" "$PNG" --out "$work/AppIcon.iconset/${entry%%:*}.png" > /dev/null
done
iconutil --convert icns "$work/AppIcon.iconset" --output "$ICNS"
check_icns "$ICNS"
rm -r "$work"
echo "icono generado: $PNG y $ICNS"
