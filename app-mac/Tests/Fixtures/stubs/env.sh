#!/bin/sh
# crewdeck falso: vuelca el entorno recibido en $STUB_ARGSFILE y devuelve un status válido
env > "$STUB_ARGSFILE"
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/status.json"; exit 0
