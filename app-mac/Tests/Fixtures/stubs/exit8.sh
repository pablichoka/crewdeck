#!/bin/sh
# crewdeck falso (código 8: doctor con avisos)
d="$(dirname "$0")/../crewdeck/macos"; cat "$d/doctor.json"; exit 8
