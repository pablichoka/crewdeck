#!/bin/bash
# Auditoría "qué haría Mole con una sesión sudo activa (simulada)": sudo falso que sale 0 y anota. No ejecuta nada real.
B="$(cd "$(dirname "$0")" && pwd)"
W="$(cd "$B/.." && pwd)"
S="$W/build/sudo-permissive-audit"
T="$B/trees/Crewdeck.app/Contents/Resources/mole"
mkdir -p "$S"
run() { # name, args...
  local name="$1"; shift
  export CREWDECK_SUDO_LOG="$S/$name.sudo-calls.log"; : > "$CREWDECK_SUDO_LOG"
  ALARM_SECS=1800 "$B/run_sample.sh" "$S" "$name" notty "$T" /tmp/sudo-permissive "$@"
}
run optimize optimize --dry-run
run uninstall-app uninstall --dry-run "icns creator"
run clean clean --dry-run
echo DONE
