#!/bin/sh
# crewdeck falso: guarda argumentos y PATH en $STUB_ARGSFILE y devuelve un status válido
printf '%s\n%s\n' "$*" "$PATH" > "$STUB_ARGSFILE"
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/status.json"; exit 0
