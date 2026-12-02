#!/bin/bash
# Funciones comunes de los escenarios de 12.10 (se cargan con `. lib.sh`). Corre en el contenedor.
# Los resultados de las comprobaciones se anotan en $RESULTS (compartido por las tres fases).

RESULTS=${RESULTS:-/tmp/results.txt}
ALL_OUT=${ALL_OUT:-/tmp/all-output.txt} # todo lo que imprime crewdeck, para buscar el token
CRD=/home/u/.local/bin/crewdeck
DEFAULT_DATA=/home/u/.local/share/crewdeck
DATA=$DEFAULT_DATA

# Cambia el <datos> de las órdenes siguientes (XDG_DATA_HOME) o vuelve al de por defecto.
use_data() {
    if [ "$1" = default ]; then
        unset XDG_DATA_HOME
        DATA=$DEFAULT_DATA
    else
        export XDG_DATA_HOME="$1"
        DATA="$1/crewdeck"
    fi
}

banner() { printf '\n==================================================================\nESCENARIO %s\n==================================================================\n' "$*"; }
note() { printf '# %s\n' "$*"; }

state() { # <etiqueta>
    printf '[%s] <datos> = %s\n' "$1" "$DATA"
    printf '  readlink current  : %s\n' "$(readlink "$DATA/current" 2>/dev/null || echo '(no existe)')"
    printf '  readlink previous : %s\n' "$(readlink "$DATA/previous" 2>/dev/null || echo '(no existe)')"
    printf '  ls -l <datos>:\n'
    ls -l "$DATA" 2>/dev/null | sed -n '2,$p' | awk '{printf "    %s %s %s %s %s\n", $1, $3, $9, $10, $11}'
    printf '  .staging: %s entradas\n' "$(ls -A "$DATA/.staging" 2>/dev/null | wc -l | tr -d ' ')"
}

# Huella de lo que cuelga de <datos> (nombre, tipo y destino de los enlaces), sin el bloqueo ni
# .staging (staging_empty lo comprueba aparte: una ejecucion que falla pronto lo borra entero).
fingerprint() { (cd "$DATA" 2>/dev/null && find . -mindepth 1 -maxdepth 3 ! -name .core.lock ! -path './.staging*' -printf '%p %y %l\n' | sort | sha256sum | cut -c1-16); }

# Ejecuta una orden sin TTY y guarda RC, OUT y ERR; la imprime con su código y el JSON compacto.
RC=0
OUT=""
ERR=""
run() {
    printf '$ %s\n' "$*"
    OUT=$("$@" 2> /tmp/stderr.txt < /dev/null)
    RC=$?
    ERR=$(cat /tmp/stderr.txt)
    printf '%s\n%s\n' "$OUT" "$ERR" >> "$ALL_OUT"
    printf '  codigo de salida: %s\n' "$RC"
    if [ -n "$OUT" ]; then
        if printf '%s' "$OUT" | jq -e . > /dev/null 2>&1; then
            printf '%s' "$OUT" | jq -c . | sed 's/^/  stdout (json): /'
        else
            printf '%s\n' "$OUT" | sed 's/^/  stdout: /'
        fi
    fi
    [ -z "$ERR" ] || printf '%s\n' "$ERR" | sed 's/^/  stderr: /'
    return 0
}

# Ejecuta con --json y deja el JSON en $OUT.
crd() { run "$CRD" "$@"; }

pass() { printf '  [PASS] %s\n' "$1"; printf 'PASS %s\n' "$1" >> "$RESULTS"; }
fail() { printf '  [FAIL] %s\n' "$1"; printf 'FAIL %s\n' "$1" >> "$RESULTS"; }

# expect <descripción> <orden de shell...>: pasa si la orden sale con 0.
expect() {
    local desc="$1"
    shift
    if "$@" > /dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

expect_rc() { # <descripción> <código esperado>
    if [ "$RC" = "$2" ]; then pass "$1 (codigo $2)"; else fail "$1 (esperado $2, fue $RC)"; fi
}

# jq sobre $OUT: expect_jq <descripción> <filtro que debe dar true>
expect_jq() {
    if printf '%s' "$OUT" | jq -e "$2" > /dev/null 2>&1; then pass "$1"; else fail "$1 [filtro: $2]"; fi
}

link_is() { [ "$(readlink "$DATA/$1" 2> /dev/null)" = "$2" ]; }
no_link() { [ ! -e "$DATA/$1" ] && [ ! -L "$DATA/$1" ]; }
staging_empty() { [ -z "$(ls -A "$DATA/.staging" 2> /dev/null)" ]; }

# unchanged <huella anterior>: current, previous, árboles y .staging iguales.
unchanged() { [ "$(fingerprint)" = "$1" ]; }
