#!/bin/sh
# crewdeck falso (código 3 con error needs_privileges)
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/manual-error-needs-privileges.json"; exit 3
