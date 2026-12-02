#!/bin/bash
# Driver de muestras. usage: drive.sh OUTDIR TREE PATHPREFIX(or "") CASES...
# CASES: nombres de la tabla (status analyze-dl analyze history list clean optimize installer uninstall uninstall-app:<App>)
B="$(cd "$(dirname "$0")" && pwd)"
OUT="$1"; TREE="$2"; PFX="$3"; shift 3
for c in "$@"; do
  for m in notty tty; do
    case "$c" in
      status)     "$B/run_sample.sh" "$OUT" status-json "$m" "$TREE" "$PFX" status --json ;;
      analyze-dl) "$B/run_sample.sh" "$OUT" analyze-json-downloads "$m" "$TREE" "$PFX" analyze --json "$HOME/Downloads" ;;
      analyze)    "$B/run_sample.sh" "$OUT" analyze-json "$m" "$TREE" "$PFX" analyze --json ;;
      history)    "$B/run_sample.sh" "$OUT" history-json "$m" "$TREE" "$PFX" history --json ;;
      list)       "$B/run_sample.sh" "$OUT" uninstall-list "$m" "$TREE" "$PFX" uninstall --list ;;
      clean)      "$B/run_sample.sh" "$OUT" clean-dry-run "$m" "$TREE" "$PFX" clean --dry-run ;;
      optimize)   "$B/run_sample.sh" "$OUT" optimize-dry-run "$m" "$TREE" "$PFX" optimize --dry-run ;;
      installer)  "$B/run_sample.sh" "$OUT" installer-dry-run "$m" "$TREE" "$PFX" installer --dry-run ;;
      uninstall)  "$B/run_sample.sh" "$OUT" uninstall-dry-run "$m" "$TREE" "$PFX" uninstall --dry-run ;;
      uninstall-app:*) app="${c#uninstall-app:}"; "$B/run_sample.sh" "$OUT" uninstall-dry-run-app "$m" "$TREE" "$PFX" uninstall --dry-run "$app" ;;
    esac
  done
done
echo DONE
