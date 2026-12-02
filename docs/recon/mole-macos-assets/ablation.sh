#!/bin/bash
# Ablación del árbol mínimo (H-37): quita UN componente del árbol completo y prueba los 4 comandos.
# Resultado por comando: OK (salida esperada), FALLA (salida/errores distintos). Árboles en $B/ablation/<n>/.
B="$(cd "$(dirname "$0")" && pwd)"
FULL="$B/trees/Crewdeck.app/Contents/Resources/mole"
OUT="$B/ablation"; mkdir -p "$OUT"
export MO_NO_OPLOG=1
cd "$HOME" || exit 1

check() { # tree name
  local t="$1" r=""
  # status --json
  ALARM_SECS=90 perl "$B/alarm.pl" "$t/mo" status --json </dev/null >"$t.o" 2>"$t.e"; rc=$?
  if [[ $rc -eq 0 ]] && grep -q '"collected_at"' "$t.o"; then r+="status=OK "; else r+="status=FALLA(rc=$rc) "; fi
  # analyze --json ~/Downloads
  ALARM_SECS=90 perl "$B/alarm.pl" "$t/mo" analyze --json "$HOME/Downloads" </dev/null >"$t.o" 2>"$t.e"; rc=$?
  if [[ $rc -eq 0 ]] && grep -q '"scan_status"' "$t.o"; then r+="analyze=OK "; else r+="analyze=FALLA(rc=$rc) "; fi
  # uninstall --list
  ALARM_SECS=120 perl "$B/alarm.pl" "$t/mo" uninstall --list </dev/null >"$t.o" 2>"$t.e"; rc=$?
  if [[ $rc -eq 0 ]] && grep -q '"bundle_id"' "$t.o"; then r+="list=OK "; else r+="list=FALLA(rc=$rc) "; fi
  # clean --dry-run (solo arranque: 45 s; basta con que cargue todos los módulos y llegue a la primera sección)
  ALARM_SECS=45 perl "$B/alarm.pl" "$t/mo" clean --dry-run </dev/null >"$t.o" 2>"$t.e"; rc=$?
  if grep -q 'User essentials' "$t.o" && ! grep -Eq "$t/(lib|bin)/[^:]*: No such file|$t/mo: No such file" "$t.e"; then r+="clean=OK "; else r+="clean=FALLA(rc=$rc: $(head -c 110 "$t.e" | sed "s#$B/ablation/##g" | tr '\n' ' ')) "; fi
  echo "$r"
}

while read -r name excl; do
  [[ -z "$name" ]] && continue
  t="$OUT/$name"; mkdir -p "$t"
  args=()
  for e in $excl; do args+=(--exclude "/$e"); done
  rsync -a "${args[@]}" "$FULL"/ "$t"/
  printf '%-22s excluye [%s] -> ' "$name" "$excl"
  check "$t"
done <<'EOF'
control-completo
sin-lib-clean lib/clean
sin-lib-uninstall lib/uninstall
sin-lib-ui lib/ui
sin-lib-optimize lib/optimize
sin-lib-check lib/check
sin-manage-whitelist lib/manage/whitelist.sh
sin-manage-update lib/manage/update.sh
sin-manage-remove lib/manage/remove.sh
sin-manage-purge_paths lib/manage/purge_paths.sh
sin-bin-otros bin/optimize.sh bin/installer.sh bin/purge.sh bin/slim.sh bin/touchid.sh bin/completion.sh bin/history.sh
sin-bin-uninstall bin/uninstall.sh
sin-bin-clean bin/clean.sh
sin-bin-status bin/status.sh
sin-bin-analyze bin/analyze.sh
sin-go-status bin/status-go
sin-go-analyze bin/analyze-go
sin-mo mo
EOF
echo DONE
