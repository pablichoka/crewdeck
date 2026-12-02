#!/bin/bash
# usage: run_sample.sh OUTDIR NAME MODE(notty|tty) TREE PATHPREFIX(or "") mo-args...
set -u
OUT="$1"; NAME="$2"; MODE="$3"; TREE="$4"; PFX="${5:-}"; shift 5
B="$(cd "$(dirname "$0")" && pwd)"
export ALARM_PL="$B/alarm.pl" ALARM_SECS="${ALARM_SECS:-300}" MO_NO_OPLOG=1
[[ -n "$PFX" ]] && export PATH="$PFX:$PATH"
mkdir -p "$OUT"
base="$OUT/$NAME.$MODE"
cd "$HOME"
if [[ "$MODE" == notty ]]; then
  perl "$ALARM_PL" "$TREE/mo" "$@" </dev/null >"$base.stdout" 2>"$base.stderr"
  echo $? >"$base.exit"
else
  rm -f "$base.exit"
  script -q /dev/null "$B/tty_inner.sh" "$base.exit" "$TREE/mo" "$@" </dev/null >"$base.stdout" 2>"$base.script-stderr"
  echo "script_rc=$?" >>"$base.script-stderr"
fi
echo "$NAME $MODE exit=$(cat "$base.exit" 2>/dev/null) bytes=$(wc -c <"$base.stdout")"
