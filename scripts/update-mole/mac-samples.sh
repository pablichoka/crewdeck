#!/usr/bin/env bash
# mac-samples.sh: toma las muestras de macOS con el `mo` de un paquete desempaquetado, en el Mac.
# Solo --dry-run, --json de lectura y --list (lista en samples.macos.txt), con MO_NO_OPLOG=1 y el `sudo`
# falso de P-08 delante en el PATH. No necesita Rust. Usa perl (alarm) y script(1), que trae macOS.
#
# Uso: mac-samples.sh <carpeta-del-arbol-con-mo> <carpeta-de-salida> <carpeta-del-sudo-falso> [lista]
set -u
TREE="$1"
OUT="$2"
SHIM="$3"
LIST="${4:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/samples.macos.txt}"
MO="$TREE/mo"
[ -x "$MO" ] || {
    echo "mac-samples: no existe $MO" >&2
    exit 2
}
[ -x "$SHIM/sudo" ] || {
    echo "mac-samples: falta el sudo falso en $SHIM" >&2
    exit 2
}
mkdir -p "$OUT"
export MO_NO_OPLOG=1
PATH="$SHIM:$PATH"
export PATH

INNER="$OUT/.tty_inner.sh"
cat > "$INNER" << 'EOS'
#!/bin/sh
exitfile="$1"; tmo="$2"; shift 2
perl -e 'alarm shift; exec @ARGV' "$tmo" "$@"
echo $? > "$exitfile"
EOS
chmod 755 "$INNER"

cd "$HOME" || exit 2
while IFS='|' read -r slug kind args; do
    case "$slug" in '' | '#'*) continue ;; esac
    tmo=300
    case "$kind" in
        notty:*)
            tmo="${kind#notty:}"
            kind=notty
            ;;
    esac
    read -r -a argv <<< "$args"
    for i in "${!argv[@]}"; do argv[$i]="${argv[$i]//@HOME@/$HOME}"; done
    case "$slug" in
        */)
            d="$OUT/${slug%/}"
            mkdir -p "$d"
            base="$d/notty"
            {
                echo "PATH=<sudo falso de P-08>:\$PATH MO_NO_OPLOG=1 perl alarm($tmo) mo ${argv[*]} </dev/null"
                echo "(sin TTY; sudo falso de P-08 delante en el PATH; solo --dry-run)"
            } > "$d/command.txt"
            ;;
        *) base="$OUT/$slug.notty" ;;
    esac
    perl -e 'alarm shift; exec @ARGV' "$tmo" "$MO" "${argv[@]}" < /dev/null > "$base.stdout" 2> "$base.stderr"
    echo $? > "$base.exit"
    echo "muestra $slug notty: exit=$(cat "$base.exit") bytes=$(wc -c < "$base.stdout" | tr -d ' ')" >&2
    if [ "$kind" = both ]; then
        t="$OUT/$slug.tty"
        rm -f "$t.exit"
        script -q /dev/null "$INNER" "$t.exit" "$tmo" "$MO" "${argv[@]}" < /dev/null > "$t.stdout" 2> "$t.script-stderr"
        echo "script_rc=$?" >> "$t.script-stderr"
        echo "muestra $slug tty: exit=$(cat "$t.exit" 2> /dev/null) bytes=$(wc -c < "$t.stdout" | tr -d ' ')" >&2
    fi
done < "$LIST"
rm -f "$INNER"
