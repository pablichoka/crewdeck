#!/bin/sh
# crewdeck falso (código 4: unsupported_on_platform)
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/error-unsupported.json"; exit 4
