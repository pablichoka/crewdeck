#!/bin/sh
# crewdeck falso (código 3 con informe de clean --apply)
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/manual-clean-applied-privileges.json"; exit 3
