#!/bin/bash
# Auditoría: las cuatro --dry-run con el sudo falso que ANOTA cada llamada (CREWDECK_SUDO_LOG).
B="$(cd "$(dirname "$0")" && pwd)"
W="$(cd "$B/.." && pwd)"
S="$W/build/sudo-audit"
T="$B/trees/Crewdeck.app/Contents/Resources/mole"
mkdir -p "$S"
case "$1" in
  clean)
    export CREWDECK_SUDO_LOG="$S/clean-dry-run.sudo-calls.log"; : > "$CREWDECK_SUDO_LOG"
    ALARM_SECS=1800 "$B/run_sample.sh" "$S" clean-dry-run notty "$T" /tmp/nosudo-log clean --dry-run ;;
  others)
    export CREWDECK_SUDO_LOG="$S/optimize.sudo-calls.log"; : > "$CREWDECK_SUDO_LOG"
    "$B/run_sample.sh" "$S" optimize notty "$T" /tmp/nosudo-log optimize --dry-run
    export CREWDECK_SUDO_LOG="$S/installer.sudo-calls.log"; : > "$CREWDECK_SUDO_LOG"
    "$B/run_sample.sh" "$S" installer notty "$T" /tmp/nosudo-log installer --dry-run
    export CREWDECK_SUDO_LOG="$S/uninstall.sudo-calls.log"; : > "$CREWDECK_SUDO_LOG"
    "$B/run_sample.sh" "$S" uninstall notty "$T" /tmp/nosudo-log uninstall --dry-run
    export CREWDECK_SUDO_LOG="$S/uninstall-app.sudo-calls.log"; : > "$CREWDECK_SUDO_LOG"
    "$B/run_sample.sh" "$S" uninstall-app notty "$T" /tmp/nosudo-log uninstall --dry-run "icns creator"
    export CREWDECK_SUDO_LOG="$S/optimize-tty.sudo-calls.log"; : > "$CREWDECK_SUDO_LOG"
    "$B/run_sample.sh" "$S" optimize tty "$T" /tmp/nosudo-log optimize --dry-run ;;
esac
echo DONE
