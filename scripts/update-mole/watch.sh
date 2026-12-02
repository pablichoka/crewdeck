#!/usr/bin/env bash
# watch.sh: lista de vigilancia de un candidato (seccion 10, paso 5; H-30, H-33, H-34).
# Cubre lo que el diff de campos no ve: cambios de significado en los productores de datos de Mole,
# lineas nuevas que llaman a sudo y la guarda que deja `mo update` inerte.
#
# Uso: watch.sh <linux|macos> <clon> <commit-viejo> <commit-nuevo> [<ref-fijado>]
#   <clon>  clon completo de Mole con los dos commits y, en HEAD, el arbol ya parcheado (el que deja build-mole.sh --keep)
#
# Salida: texto en Markdown. Codigo 0 sin avisos, 10 con avisos, 50 si falta la guarda de `mo update`, 2 uso.
set -u
OS="${1:-}"
CLONE="${2:-}"
OLD="${3:-}"
NEW="${4:-}"
PIN="${5:-}"
if [ -z "$OS" ] || [ -z "$NEW" ] || [ ! -d "$CLONE" ]; then
    echo "uso: watch.sh <linux|macos> <clon> <commit-viejo> <commit-nuevo> [<ref-fijado>]" >&2
    exit 2
fi
case "$OS" in
    linux) PATHS="cmd/status cmd/analyze bin/clean.sh bin/uninstall.sh lib/optimize lib/core/common.sh bin/update.sh" ;;
    macos) PATHS="cmd/status cmd/analyze bin/clean.sh bin/optimize.sh bin/installer.sh bin/uninstall.sh lib/clean lib/optimize lib/uninstall lib/core/sudo.sh lib/manage/update.sh mole" ;;
    *)
        echo "watch: so desconocido: $OS" >&2
        exit 2
        ;;
esac
G() { git -C "$CLONE" "$@"; }
T="$(mktemp -d "${TMPDIR:-/tmp}/watch.XXXXXX")"
trap 'rm -rf "$T"' EXIT
RC=0
CODE=0
warn() { RC=10; }

echo "Rutas vigiladas: \`$PATHS\`"
echo

# ---- 1. commits que tocan los productores de datos
if [ "$OLD" = "$NEW" ]; then
    echo "Mismo commit que el fijado: el rango esta vacio."
else
    # shellcheck disable=SC2086
    G log --reverse --format='@@ %h %s' --name-only "$OLD..$NEW" -- $PATHS > $T/w.log 2> /dev/null
    N="$(grep -c '^@@ ' $T/w.log)"
    TOTAL="$(G rev-list --count "$OLD..$NEW")"
    echo "Commits de \`$OLD..$NEW\`: $TOTAL; los que tocan productores de datos: **$N**."
    if [ "$N" -gt 0 ]; then
        warn
        echo
        echo '```'
        awk '/^@@ /{sub(/^@@ /,""); print; next} NF{print "    " $0}' $T/w.log
        echo '```'
        echo
        echo "AVISO: cambios que pueden alterar el significado de un campo sin cambiar su nombre ni su tipo (H-30). Revisar cada commit."
    fi
    rm -f $T/w.log
fi
echo

# ---- 2. lineas que mencionan sudo (lib/ y bin/)
sudo_lines() { # <commit>
    G grep -I -w sudo "$1" -- lib bin 2> /dev/null | sed "s/^$1://" | LC_ALL=C sort -u
}
sudo_lines "$OLD" > $T/w.old
sudo_lines "$NEW" > $T/w.new
NO="$(wc -l < $T/w.old | tr -d ' ')"
NN="$(wc -l < $T/w.new | tr -d ' ')"
LN="$(LC_ALL=C comm -13 $T/w.old $T/w.new)"
echo "Lineas de \`lib/\` y \`bin/\` que mencionan sudo: $NO en el commit fijado, $NN en el nuevo."
if [ -n "$LN" ]; then
    warn
    echo
    echo "AVISO: lineas nuevas o cambiadas con sudo (revisar P-08: que pasen por el bloqueo):"
    echo '```'
    printf '%s\n' "$LN" | head -20 | cut -c1-200
    [ "$(printf '%s\n' "$LN" | wc -l)" -le 20 ] || echo "... ($(printf '%s\n' "$LN" | wc -l | tr -d ' ') en total)"
    echo '```'
fi
rm -f $T/w.old $T/w.new
echo

# ---- 3. la guarda contra `mo update`
if [ "$OS" = linux ]; then
    # H-22, H-34: mole_runs_installed_tree se define en lib/core/base.sh y bin/update.sh la llama antes de actuar
    DEF="$(G show "$NEW:lib/core/base.sh" 2> /dev/null | grep -c 'mole_runs_installed_tree()')"
    USE="$(G show "$NEW:bin/update.sh" 2> /dev/null | grep -n 'mole_runs_installed_tree' | head -1 | cut -d: -f1)"
    if [ "$DEF" -ge 1 ] && [ -n "$USE" ]; then
        echo "Guarda de \`mo update\` (Linux): \`mole_runs_installed_tree\` definida en \`lib/core/base.sh\` y usada en \`bin/update.sh:$USE\`. Correcto."
    else
        CODE=50
        echo "**GUARDA AUSENTE**: \`mole_runs_installed_tree\` no esta definida (\`base.sh\`: $DEF) o ya no la usa \`bin/update.sh\` (${USE:-sin uso}). \`mo update\` podria sustituir el Mole parcheado por el oficial (H-22, H-34). No aceptar: hace falta un parche propio que la restaure."
    fi
    # filas nuevas del ledger (H-33)
    if G cat-file -e "$NEW:docs/ledger.md" 2> /dev/null; then
        G show "$NEW:docs/ledger.md" | awk '/^## Releases/{f=1;next} /^## /{f=0} f && /^\| `V/' > $T/w.led
        : > $T/w.ledn
        while IFS= read -r row; do
            tag="$(printf '%s\n' "$row" | sed -n 's/^| `\([^`]*\)`.*/\1/p')"
            [ -n "$tag" ] || continue
            if [ -n "$PIN" ] && [ "$tag" != "$PIN" ] && [ "$(printf '%s\n%s\n' "$PIN" "$tag" | sort -V | tail -1)" = "$tag" ]; then
                printf '%s\n' "$row" | cut -c1-260 >> $T/w.ledn
            fi
        done < $T/w.led
        if [ -s $T/w.ledn ]; then
            warn
            echo
            echo "Filas nuevas de la tabla «Releases» de \`docs/ledger.md\`:"
            echo '```'
            cat $T/w.ledn
            echo '```'
        else
            echo "Ledger (\`docs/ledger.md\`): ninguna fila de release posterior a \`${PIN:-el commit fijado}\`."
        fi
        rm -f $T/w.led $T/w.ledn
    fi
else
    # P-18: el parche 0001-no-self-update.patch define `mole_is_crewdeck_managed` (que mira `.crewdeck-manifest.json`) y la
    # llama en las primeras lineas de `update_mole`, antes de cualquier red o escritura.
    UPD="$(G show "HEAD:lib/manage/update.sh" 2> /dev/null)"
    START="$(printf '%s\n' "$UPD" | grep -n '^update_mole()' | head -1 | cut -d: -f1)"
    FUNC="$(printf '%s\n' "$UPD" | awk '/^[a-z_]+\(\) \{/ { name = $1 } /crewdeck-manifest\.json/ && !/^[ \t]*#/ { print name; exit }')"
    GUARD=""
    if [ -n "$START" ] && [ -n "$FUNC" ]; then
        GUARD="$(printf '%s\n' "$UPD" | awk -v s="$START" -v f="${FUNC%()}" 'NR > s && NR <= s + 30 && index($0, f) { print NR; exit }')"
    fi
    if [ -n "$START" ] && [ -n "$GUARD" ]; then
        echo "Guarda de \`mo update\` (macOS, P-18): \`${FUNC}\` (comprueba \`.crewdeck-manifest.json\`) se llama en \`lib/manage/update.sh:$GUARD\`, a $((GUARD - START)) lineas del principio de \`update_mole\` (\`:$START\`). Correcto."
    else
        CODE=50
        echo "**GUARDA AUSENTE**: en el arbol parcheado, \`update_mole\` (${START:-no encontrada}) no llama al principio a la funcion que comprueba \`.crewdeck-manifest.json\` (${FUNC:-sin comprobacion}). En macOS \`mo update\` no es inerte (H-36): sobrescribiria el Mole parcheado. No aceptar: \`0001-no-self-update.patch\` tiene que seguir aplicando y dejar la guarda antes de cualquier red o escritura."
    fi
fi

[ "$CODE" -eq 0 ] || exit "$CODE"
exit "$RC"
