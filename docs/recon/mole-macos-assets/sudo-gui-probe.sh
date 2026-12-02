#!/bin/bash
# Sonda: ¿qué hace Mole (lib/core/sudo.sh) cuando `sudo` es el falso de P-08 y NO hay terminal de control?
# Todo con registradores: `osascript` y `sudo` NO son los reales (no aparece ningún diálogo ni se pide nada).
# usage: sudo-gui-probe.sh TREE [MOLE_NO_SUDO_PATCH_ENV...]
TREE="$1"; shift
REC=$(mktemp -d "${TMPDIR:-/tmp}/r1-gui.XXXXXX")
for c in osascript sudo; do
  printf '#!/bin/sh\necho "%s $*" >> %s/%s.calls\nexit 1\n' "$c" "$REC" "$c" > "$REC/$c"; chmod +x "$REC/$c"
done
: > "$REC/osascript.calls"; : > "$REC/sudo.calls"
export PATH="$REC:$PATH" MO_NO_OPLOG=1
env "$@" bash -c '
  SCRIPT_DIR="$1"; set +e
  source "$SCRIPT_DIR/lib/core/common.sh" > /dev/null 2>&1
  echo "tty de control: $([[ -r /dev/tty ]] && (: < /dev/tty) 2>/dev/null && echo SI || echo NO)"
  ensure_sudo_session "probe" ; echo "ensure_sudo_session rc=$?"
' _ "$TREE" < /dev/null 2>&1 | sed 's/^/  | /'
echo "  osascript (diálogo de contraseña): $(wc -l < "$REC/osascript.calls" | tr -d ' ') llamadas"; sed 's/^/    /' "$REC/osascript.calls" | cut -c1-160
echo "  sudo falso: $(wc -l < "$REC/sudo.calls" | tr -d ' ') llamadas"; sed 's/^/    /' "$REC/sudo.calls" | cut -c1-120
