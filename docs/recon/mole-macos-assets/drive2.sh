#!/bin/bash
# Tanda 2: muestras largas y comparación con el sudo falso (P-08 a) en el PATH.
B="$(cd "$(dirname "$0")" && pwd)"
W="$(cd "$B/.." && pwd)"
S="$W/out/contracts/samples/macos"
T="$B/trees/Crewdeck.app/Contents/Resources/mole"
case "$1" in
  full-baseline)  # clean --dry-run completo, sin tope de 300 s (alarm 1800), sin sudo falso
    ALARM_SECS=1800 "$B/run_sample.sh" "$S" clean-dry-run-full notty "$T" "" clean --dry-run
    ALARM_SECS=1800 "$B/run_sample.sh" "$S" clean-dry-run-full tty "$T" "" clean --dry-run ;;
  shim-clean)     # clean --dry-run con el sudo falso delante en el PATH
    ALARM_SECS=1800 "$B/run_sample.sh" "$S/nosudo" clean-dry-run notty "$T" /tmp/nosudo clean --dry-run
    ALARM_SECS=1800 "$B/run_sample.sh" "$S/nosudo" clean-dry-run tty "$T" /tmp/nosudo clean --dry-run ;;
  shim-others)
    "$B/run_sample.sh" "$S/nosudo" optimize-dry-run notty "$T" /tmp/nosudo optimize --dry-run
    "$B/run_sample.sh" "$S/nosudo" optimize-dry-run tty "$T" /tmp/nosudo optimize --dry-run
    "$B/run_sample.sh" "$S/nosudo" installer-dry-run notty "$T" /tmp/nosudo installer --dry-run
    "$B/run_sample.sh" "$S/nosudo" uninstall-dry-run notty "$T" /tmp/nosudo uninstall --dry-run
    "$B/run_sample.sh" "$S/nosudo" uninstall-dry-run-app notty "$T" /tmp/nosudo uninstall --dry-run "icns creator"
    ALARM_SECS=60 "$B/run_sample.sh" "$S/nosudo" installer-dry-run tty "$T" /tmp/nosudo installer --dry-run
    ALARM_SECS=60 "$B/run_sample.sh" "$S/nosudo" uninstall-dry-run tty "$T" /tmp/nosudo uninstall --dry-run
    ALARM_SECS=60 "$B/run_sample.sh" "$S/nosudo" uninstall-dry-run-app tty "$T" /tmp/nosudo uninstall --dry-run "icns creator" ;;
esac
echo DONE
