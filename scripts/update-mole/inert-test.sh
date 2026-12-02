#!/bin/bash
# inert-test.sh: `mo update` (y `--nightly` en Linux) tienen que quedar inertes en un arbol de Crewdeck.
# Corre en un contenedor debian:bookworm SIN red (--network none), como usuario no root.
#   linux: el arbol del paquete va a ~/.local/share/crewdeck/mole-<v>/ con `current`; `mo update`,
#          `mo update --force` y `mo update --nightly` se niegan (guarda mole_runs_installed_tree, H-22, H-34).
#   macos: el arbol lleva `.crewdeck-manifest.json` (lo pone `crewdeck core update`); `mole update`
#          se niega (parche 0001-no-self-update, P-18). Control sin el marcador: solo informativo.
# curl, wget, git, go y sudo van delante en el PATH como registradores: cualquier intento de red o de
# privilegios queda en /tmp/attempts.log. Ademas, el SHA256 de todo $HOME antes y despues tiene que ser igual.
# Monta: /tree (arbol desempaquetado del paquete, solo lectura), /out (salida).
# Uso: inert-test.sh <linux|macos>
set -u
OS="$1"
OUT=/tmp/out
mkdir -p "$OUT"
useradd -m u
mkdir -p /opt/rec
for c in curl wget git go sudo; do
    printf '#!/bin/sh\necho "%s $*" >> /tmp/attempts.log\nexit 1\n' "$c" > "/opt/rec/$c"
    chmod 755 "/opt/rec/$c"
done
: > /tmp/attempts.log
chmod 666 /tmp/attempts.log

snap() { su u -s /bin/bash -c 'cd ~ && { find . -xdev -printf "%p %y %m %s %l\n"; find . -xdev -type f -exec sha256sum {} +; } | sort' > "$1"; }
step() { # <etiqueta> <orden relativa a ~> -> escribe en $OUT/inert.txt; deja RC en $LAST_RC y los intentos en $LAST_ATT
    : > /tmp/attempts.log
    {
        echo
        echo "### $1"
        echo "\$ $2"
    } >> "$OUT/inert.txt"
    su u -s /bin/bash -c "export PATH=/opt/rec:\$PATH MO_NO_OPLOG=1; cd ~; timeout 60 $2 </dev/null 2>&1" >> "$OUT/inert.txt" 2>&1
    LAST_RC=$?
    LAST_ATT="$(wc -l < /tmp/attempts.log | tr -d ' ')"
    {
        echo "[exit=$LAST_RC]"
        echo "intentos (curl/wget/git/go/sudo): $LAST_ATT $(tr '\n' ';' < /tmp/attempts.log)"
    } >> "$OUT/inert.txt"
}

: > "$OUT/inert.txt"
{
    echo "# $OS: update inerte desde un arbol de Crewdeck ($(. /etc/os-release; echo "$PRETTY_NAME") $(uname -m), sin red)"
} >> "$OUT/inert.txt"

if [ "$OS" = linux ]; then
    su u -s /bin/bash -c 'd=$HOME/.local/share/crewdeck; mkdir -p $d && cp -R /tree $d/mole-x && ln -s mole-x $d/current'
    snap /tmp/before
    step "update" ".local/share/crewdeck/current/mo update"
    UPD_RC=$LAST_RC
    UPD_ATT=$LAST_ATT
    step "update --force" ".local/share/crewdeck/current/mo update --force"
    FORCE_RC=$LAST_RC
    FORCE_ATT=$LAST_ATT
    step "update --nightly" ".local/share/crewdeck/current/mo update --nightly"
    NIGHT_RC=$LAST_RC
    NIGHT_ATT=$LAST_ATT
    snap /tmp/after
else
    su u -s /bin/bash -c 'd=$HOME/crewdeck; mkdir -p $d && cp -R /tree $d/mole-x && printf "{\"format\":1}\n" > $d/mole-x/.crewdeck-manifest.json'
    snap /tmp/before
    step "update con marcador" "crewdeck/mole-x/mole update"
    UPD_RC=$LAST_RC
    UPD_ATT=$LAST_ATT
    FORCE_RC=$LAST_RC
    FORCE_ATT=0
    step "update --nightly con marcador" "crewdeck/mole-x/mole update --nightly"
    NIGHT_RC=$LAST_RC
    NIGHT_ATT=$LAST_ATT
    snap /tmp/after
fi
if diff /tmp/before /tmp/after > /tmp/home.diff; then
    DIFF=0
    echo "### diff de todo \$HOME (antes y despues): vacio" >> "$OUT/inert.txt"
else
    DIFF=1
    if [ "$OS" = macos ]; then
        # El registro propio de Mole (~/Library/Logs/mole, ~/.cache/mole/tmp) se crea al arrancar `mole`, antes de la
        # guarda: no es red ni escritura del arbol; se anota y se ignora. Cualquier otra diferencia cuenta.
        awk '/^[<>]/ { p = $2; if (length(p) == 64) p = $3
            if (p ~ /^\.\/(\.cache|Library|Library\/Logs)$/ || p ~ /^\.\/(\.cache\/mole|Library\/Logs\/mole)(\/|$)/) next
            print }' /tmp/home.diff > /tmp/home.diff.rest
        if [ ! -s /tmp/home.diff.rest ]; then
            DIFF=0
            {
                echo "### diff de todo \$HOME (antes y despues): solo el registro propio de Mole (informativo)"
                head -20 /tmp/home.diff
            } >> "$OUT/inert.txt"
        fi
    fi
    if [ "$DIFF" = 1 ]; then
        {
            echo "### diff de todo \$HOME (antes y despues): HAY DIFERENCIAS"
            head -40 /tmp/home.diff
        } >> "$OUT/inert.txt"
    fi
fi
if [ "$OS" = macos ]; then
    # Control informativo: sin el marcador el parche no actua.
    su u -s /bin/bash -c 'rm -f $HOME/crewdeck/mole-x/.crewdeck-manifest.json'
    step "CONTROL sin marcador (informativo)" "crewdeck/mole-x/mole update"
    echo "(el control no cuenta para el veredicto)" >> "$OUT/inert.txt"
fi
{
    echo "INERT_UPDATE_RC=$UPD_RC"
    echo "INERT_UPDATE_ATTEMPTS=$UPD_ATT"
    echo "INERT_FORCE_RC=$FORCE_RC"
    echo "INERT_FORCE_ATTEMPTS=$FORCE_ATT"
    echo "INERT_NIGHTLY_RC=$NIGHT_RC"
    echo "INERT_NIGHTLY_ATTEMPTS=$NIGHT_ATT"
    echo "INERT_HOME_DIFF=$DIFF"
} > "$OUT/result.env"
cp -R "$OUT/." /out/
chown -R "${HOSTUID:-501}:${HOSTGID:-20}" /out
