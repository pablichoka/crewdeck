#!/bin/bash
# core-update-6b.sh: paso 6b del ciclo de Linux. En un contenedor debian:bookworm, como usuario no root:
# instala el paquete VIGENTE con `crewdeck core update --from /old`, actualiza al candidato con
# `crewdeck core update --from /new` y comprueba `crewdeck doctor` (salida 0).
# Monta: /bin-crewdeck/crewdeck (binario musl de R21), /old (core/linux vigente), /new (core/linux candidato), /out.
# El `apt-get -y` solo aprovisiona procps en el contenedor desechable (Mole lo necesita para sus reglas de cache).
set -u
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq > /dev/null 2>&1
apt-get install -y -qq procps > /dev/null 2>&1
useradd -m u
install -m 755 /bin-crewdeck/crewdeck /usr/local/bin/crewdeck
run() {
    echo "\$ (como u) $1"
    su u -s /bin/bash -c "$1" 2>&1
    echo "[exit=$?]"
}
{
    run 'crewdeck --version </dev/null'
    run 'crewdeck core update --from /old </dev/null'
    run 'ls -l ~/.local/share/crewdeck'
    run 'crewdeck core update --from /new </dev/null'
    run 'ls -l ~/.local/share/crewdeck'
    run 'crewdeck core status --json --offline </dev/null'
    run 'crewdeck doctor </dev/null'
} > /tmp/6b.txt
cat /tmp/6b.txt
# las tres que cuentan: update (vigente), update (candidato), doctor
n=0
bad=0
for pat in 'core update --from /old' 'core update --from /new' 'crewdeck doctor'; do
    n=$((n + 1))
    code="$(awk -v p="$pat" 'index($0, p) { f = 1; next } f && /^\[exit=/ { gsub(/[^0-9]/, "", $0); print; exit }' /tmp/6b.txt)"
    [ "$code" = 0 ] || bad=1
done
mkdir -p /out
cp /tmp/6b.txt /out/ 2> /dev/null
exit "$bad"
