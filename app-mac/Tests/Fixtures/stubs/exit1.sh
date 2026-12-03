#!/bin/sh
# crewdeck falso (código 1: backend_failed)
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/error-backend-failed.json"; exit 1
