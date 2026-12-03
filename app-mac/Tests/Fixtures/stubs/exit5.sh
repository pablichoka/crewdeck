#!/bin/sh
# crewdeck falso (código 5: backend_unavailable)
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/error-backend-unavailable.json"; exit 5
