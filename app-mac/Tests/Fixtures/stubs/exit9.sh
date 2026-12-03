#!/bin/sh
# crewdeck falso (código 9: doctor con errores)
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/manual-doctor-errors.json"; exit 9
