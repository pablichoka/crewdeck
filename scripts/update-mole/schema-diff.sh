#!/usr/bin/env bash
# schema-diff.sh: diff de esquema entre las muestras vigentes y las candidatas (seccion 10, paso 4).
#
# Uso: schema-diff.sh <vigentes> <candidatas> [<so>]
#   <vigentes>    raiz con linux/ y macos/ (contracts/samples)
#   <candidatas>  raiz con la carpeta del SO candidato (contracts/samples/candidates/<so>-<ver>+<c7>)
#   <so>          linux | macos (por defecto, el que tenga la raiz candidata)
#
# Por cada JSON (`notty.stdout`, `real.stdout`): el conjunto `ruta -> tipo` con jq (indices de lista = `[]`).
#   - campo quitado, o tipo cambiado a otro que no era ya posible: AVISO (mapeo roto)
#   - campo nuevo, o `null` frente a otro tipo: INFO
# Salidas de texto (clean, optimize, uninstall, purge --dry-run): etiquetas de linea sin cifras ni tamanos.
#   - desaparece una etiqueta privilegiada de C-16 o una etiqueta de `optimize`: AVISO; el resto: INFO
# SAME_COMMIT=1 (el candidato es el commit del lock): el codigo de Mole es el mismo, asi que una etiqueta de `optimize`
# que falta solo depende del estado de la maquina y sale como INFO.
# Solo se comparan pares presentes a los dos lados. Un campo opcional (omitempty) que falta por el entorno
# de la muestra tambien sale como AVISO: lo decide una persona.
#
# Salida: lineas `AVISO ...` e `INFO ...` y una linea final `RESUMEN ...`. Codigo 0 sin avisos, 10 con avisos, 2 uso.
set -u
V="${1:-}"
C="${2:-}"
OS="${3:-}"
if [ ! -d "$V" ] || [ ! -d "$C" ]; then
    echo "uso: schema-diff.sh <vigentes> <candidatas> [<so>]" >&2
    exit 2
fi
if [ -z "$OS" ]; then
    if [ -d "$C/linux" ]; then OS=linux; else OS=macos; fi
fi
command -v jq > /dev/null 2>&1 || {
    echo "schema-diff: falta jq" >&2
    exit 2
}
export LC_ALL=C
TAB="$(printf '\t')"
ESC="$(printf '\033')"
T="$(mktemp -d "${TMPDIR:-/tmp}/schema-diff.XXXXXX")"
trap 'rm -rf "$T"' EXIT
NAVISO=0
NINFO=0
NFILES=0
MAXLINES=25

aviso() {
    NAVISO=$((NAVISO + 1))
    echo "AVISO $*"
}
info() {
    NINFO=$((NINFO + 1))
    echo "INFO $*"
}

types() { # <fichero json> -> ruta<TAB>tipo, unicas y ordenadas
    jq -r '[paths as $p | [($p | map(if type == "number" then "[]" else . end) | join(".")), (getpath($p) | type)] | @tsv] | unique[]' "$1" 2> /dev/null
}

json_diff() { # <etiqueta> <vigente> <candidata>
    local label="$1" v="$2" c="$3" n=0 sev what path det
    types "$v" > "$T/v.t"
    types "$c" > "$T/c.t"
    awk -F'\t' '
        function nonnull(s,   n, a, i, r) { n = split(s, a, " "); r = ""; for (i = 1; i <= n; i++) if (a[i] != "null") r = r " " a[i]; return r }
        function subset(s, t,   n, a, i) { n = split(s, a, " "); for (i = 1; i <= n; i++) if (index(" " t " ", " " a[i] " ") == 0) return 0; return 1 }
        NR == FNR { vt[$1] = vt[$1] " " $2; next }
        { ct[$1] = ct[$1] " " $2 }
        END {
            for (p in vt) {
                if (!(p in ct)) { print "AVISO\tcampo quitado\t" p "\t(" vt[p] " )"; continue }
                vs = nonnull(vt[p]); cs = nonnull(ct[p])
                if (vs == "" || cs == "") { if (vs != cs) print "INFO\tnull frente a otro tipo\t" p "\t(" vt[p] " ) -> (" ct[p] " )"; continue }
                if (vs != cs) {
                    if (subset(cs, vs)) print "INFO\ttipo mas estrecho\t" p "\t(" vt[p] " ) -> (" ct[p] " )"
                    else print "AVISO\ttipo cambiado\t" p "\t(" vt[p] " ) -> (" ct[p] " )"
                }
            }
            for (p in ct) if (!(p in vt)) print "INFO\tcampo nuevo\t" p "\t(" ct[p] " )"
        }' "$T/v.t" "$T/c.t" | sort > "$T/d.t"
    while IFS="$TAB" read -r sev what path det; do
        n=$((n + 1))
        if [ "$n" -le "$MAXLINES" ]; then
            if [ "$sev" = AVISO ]; then aviso "$label: $what: $path $det"; else info "$label: $what: $path $det"; fi
        elif [ "$sev" = AVISO ]; then
            NAVISO=$((NAVISO + 1))
        else
            NINFO=$((NINFO + 1))
        fi
    done < "$T/d.t"
    if [ "$n" -gt "$MAXLINES" ]; then echo "INFO $label: ... y $((n - MAXLINES)) diferencias mas (contadas, no listadas)"; fi
}

labels() { # <fichero de texto> -> etiquetas normalizadas, unicas
    sed -e "s/${ESC}\\[[0-9;?]*[A-Za-z]//g" -e 's/\r//g' "$1" \
        | sed -E -e 's/ · .*//' -e 's/^[^A-Za-z]+//' -e 's/[0-9][0-9.,]*([[:space:]]?[KMGT]?i?B)?//g' -e 's/[[:space:]]+$//' \
        | grep -E '[A-Za-z]{3}' | sort -u
}

PRIV='Package cache, older versions
Package cache, old package files
Journal logs older than 2 weeks
skipped without sudo
Needs admin access'

text_diff() { # <etiqueta> <vigente> <candidata> <slug>
    local label="$1" v="$2" c="$3" slug="$4" l
    labels "$v" > "$T/v.l"
    labels "$c" > "$T/c.l"
    while IFS= read -r l; do
        if grep -qF "$l" "$v" && ! grep -qF "$l" "$c"; then aviso "$label: desaparece la etiqueta privilegiada '$l'"; fi
    done << EOF
$PRIV
EOF
    comm -23 "$T/v.l" "$T/c.l" > "$T/gone.l"
    if [ -s "$T/gone.l" ]; then
        if [ "$slug" = optimize-dry-run ] && [ "${SAME_COMMIT:-0}" != 1 ]; then
            while IFS= read -r l; do aviso "$label: desaparece la etiqueta '$l'"; done < "$T/gone.l"
        else
            info "$label: $(wc -l < "$T/gone.l" | tr -d ' ') etiquetas ya no salen (dependen del entorno de la muestra), p. ej. '$(head -1 "$T/gone.l")'"
        fi
    fi
    comm -13 "$T/v.l" "$T/c.l" > "$T/new.l"
    if [ -s "$T/new.l" ]; then info "$label: $(wc -l < "$T/new.l" | tr -d ' ') etiquetas nuevas, p. ej. '$(head -1 "$T/new.l")'"; fi
}

(cd "$C" && find "$OS" -type f \( -name 'notty.stdout' -o -name 'real.stdout' -o -name '*.notty.stdout' \) | sort) > "$T/files"
while IFS= read -r rel; do
    case "$rel" in */nosudo/*) continue ;; esac
    if [ ! -f "$V/$rel" ]; then
        info "$rel: no hay muestra vigente con la que comparar"
        continue
    fi
    NFILES=$((NFILES + 1))
    base="${rel%.stdout}"
    slug="$(printf '%s\n' "$rel" | sed -E 's#^linux/[^/]+/##; s#^macos/##; s#/(notty|real)\.stdout$##; s#\.notty\.stdout$##')"
    vj=0
    cj=0
    jq -e . "$V/$rel" > /dev/null 2>&1 && vj=1
    jq -e . "$C/$rel" > /dev/null 2>&1 && cj=1
    if [ "$vj" = 1 ] && [ "$cj" = 1 ]; then
        json_diff "$base" "$V/$rel" "$C/$rel"
    elif [ "$vj" != "$cj" ]; then
        case "$slug" in
            uninstall-list*) info "$base: formato distinto (JSON frente a texto): una lista vacia sale como texto, es valido" ;;
            *) aviso "$base: formato distinto: vigente $([ "$vj" = 1 ] && echo JSON || echo texto), candidata $([ "$cj" = 1 ] && echo JSON || echo texto)" ;;
        esac
    else
        case "$slug" in
            clean-dry-run | optimize-dry-run | uninstall-dry-run* | purge-dry-run) text_diff "$base" "$V/$rel" "$C/$rel" "$slug" ;;
        esac
    fi
done < "$T/files"

echo "RESUMEN pares comparados=$NFILES avisos=$NAVISO info=$NINFO"
[ "$NAVISO" -eq 0 ] || exit 10
exit 0
