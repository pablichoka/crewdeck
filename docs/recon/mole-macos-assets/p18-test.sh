#!/bin/bash
# P-18: guard de `update_mole` / `check_for_updates`. Se ejecuta DENTRO de debian:bookworm, como usuario no root, sin red.
# /src  = árbol de Mole CON el parche (solo lectura)
# /orig = árbol de Mole V1.75.0 SIN parche (control, solo lectura)
# curl/wget/git/sudo se sustituyen por registradores que anotan la llamada y salen con 7.
set -u
REC=/tmp/rec
mkdir -p "$REC"
for c in curl wget git sudo; do
    printf '#!/bin/sh\necho "%s $*" >> /tmp/rec/%s.calls\nexit 7\n' "$c" "$c" > "$REC/$c"
    chmod +x "$REC/$c"
done
export PATH="$REC:$PATH" MO_NO_OPLOG=1
CASE_N=0

setup_tree() { # $1 = origen (/src|/orig) -> W
    W="/tmp/tree.$CASE_N"; mkdir -p "$W"
    cp -R "$1/mole" "$1/mo" "$1/lib" "$1/bin" "$W"/
}

run_case() { # $1 = etiqueta, $2 = /src|/orig, $3 = con|sin marcador, $4 = función
    local label="$1" origin="$2" marker="$3" fn="$4"
    CASE_N=$((CASE_N + 1)); setup_tree "$origin"
    export HOME="/tmp/home.$CASE_N"; mkdir -p "$HOME"
    for c in curl wget git sudo; do : > "$REC/$c.calls"; done
    [[ "$marker" == con ]] && echo '{"format":1}' > "$W/.crewdeck-manifest.json"
    echo "=== $label | árbol=$origin | $marker marcador | $fn"
    ( cd "$W" && bash -c '
        SCRIPT_DIR="$1"; MOLE_ENTRY_SCRIPT="$1/mole"; VERSION=1.75.0
        source "$SCRIPT_DIR/lib/core/common.sh" > /dev/null 2>&1
        source "$SCRIPT_DIR/lib/manage/update.sh"
        '"$fn"' && echo "  rc=0" || echo "  rc=$?"
    ' _ "$W" ) 2>&1 | sed 's/^/  | /'
    sleep 3   # check_for_updates lanza su consulta en segundo plano
    for c in curl wget git sudo; do printf '  registrador %-5s: %s llamadas\n' "$c" "$(wc -l < "$REC/$c.calls" | tr -d ' ')"; done
    echo "  ~/.cache/mole/version_check: $([[ -e $HOME/.cache/mole/version_check ]] && echo 'creado' || echo 'no existe')"
}

run_case "A. update_mole"       /src  con update_mole
run_case "B. update_mole"       /src  sin update_mole
run_case "C. check_for_updates" /src  con check_for_updates
run_case "D. check_for_updates" /src  sin check_for_updates
run_case "E. CONTROL V1.75.0 sin parche, con fichero marcador: update_mole"       /orig con update_mole
run_case "F. CONTROL V1.75.0 sin parche, con fichero marcador: check_for_updates" /orig con check_for_updates

# Camino real: el entrypoint `mole update` (mole:370-397) y `mole --version` no se ven afectados
for spec in "/src con" "/src sin" "/orig con"; do
    set -- $spec
    CASE_N=$((CASE_N + 1)); setup_tree "$1"; export HOME="/tmp/home.$CASE_N"; mkdir -p "$HOME"
    for c in curl wget git sudo; do : > "$REC/$c.calls"; done
    [[ "$2" == con ]] && echo '{"format":1}' > "$W/.crewdeck-manifest.json"
    echo "=== G. entrypoint: mole update | árbol=$1 | $2 marcador"
    ( cd / && "$W/mole" update 2>&1 | sed 's/^/  | /'; echo "  rc=${PIPESTATUS[0]}" )
    printf '  registrador curl: %s llamadas, sudo: %s llamadas\n' "$(wc -l < "$REC/curl.calls" | tr -d ' ')" "$(wc -l < "$REC/sudo.calls" | tr -d ' ')"
done
echo "=== H. mole --version con marcador (no debe romperse)"
CASE_N=$((CASE_N + 1)); setup_tree /src; export HOME="/tmp/home.$CASE_N"; mkdir -p "$HOME"; echo '{"format":1}' > "$W/.crewdeck-manifest.json"
( cd / && "$W/mole" --version 2>&1 | head -3 | sed 's/^/  | /' )
