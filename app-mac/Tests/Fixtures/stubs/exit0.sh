#!/bin/sh
# crewdeck falso (código 0: informe de status)
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/status.json"; exit 0
