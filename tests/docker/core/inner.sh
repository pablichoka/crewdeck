#!/bin/bash
# inner.sh: corre DENTRO del contenedor debian:bookworm (arm64), como root, lo llama run.sh.
# Prepara el usuario `u` (NOPASSWD:ALL) y el registrador de sudo de la seccion 4 del plan, deriva los
# origenes de prueba, levanta el GitHub simulado en 127.0.0.1 y ejecuta las fases de scenarios.sh.
set -u
export DEBIAN_FRONTEND=noninteractive
HERE="$(cd "$(dirname "$0")" && pwd)"

echo "== contenedor: $(. /etc/os-release && echo "$PRETTY_NAME") $(uname -m)"
apt-get update -qq > /dev/null 2>&1
apt-get install -y -qq sudo jq procps python3 minisign file curl > /dev/null 2>&1 || { echo "no se pudieron instalar las dependencias de la prueba" >&2; exit 1; }
echo "== jq $(jq --version), $(python3 --version), $(minisign -v 2>&1 | head -1 || true)"

useradd -m -s /bin/bash u
printf 'u ALL=(ALL) NOPASSWD:ALL\n' > /etc/sudoers.d/u
chmod 440 /etc/sudoers.d/u
# Registrador (seccion 4): anota los argumentos y delega en el sudo de verdad. Con printf, no echo.
mv /usr/bin/sudo /usr/bin/sudo.real
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> /tmp/sudo.calls\nexec /usr/bin/sudo.real "$@"\n' > /usr/bin/sudo
chmod 755 /usr/bin/sudo
: > /tmp/sudo.calls
: > /tmp/results.txt
: > /tmp/all-output.txt
chmod 666 /tmp/sudo.calls /tmp/results.txt /tmp/all-output.txt
echo "== registrador de sudo:"
sed 's/^/   | /' /usr/bin/sudo
echo "== usuario u: $(id u); sudo -n -u root true como u: $(su -l u -c 'sudo.real -n true 2>&1 && echo funciona' | head -1)"
: > /tmp/sudo.calls # esa comprobacion usa el sudo real a proposito; el registro empieza limpio

as_u() { su -l u -c "$*"; }

as_u "bash $HERE/scenarios.sh prep" || exit 1
as_u "nohup python3 $HERE/ghmock.py --root /home/u/work/srv --log /tmp/ghmock.log > /tmp/ghmock.out 2>&1 &"
for _ in $(seq 1 50); do
    ( : > /dev/tcp/127.0.0.1/8000 ) 2> /dev/null && ( : > /dev/tcp/127.0.0.1/8001 ) 2> /dev/null && break
    sleep 0.2
done
echo "== ghmock: $(cat /tmp/ghmock.out)"

as_u "bash $HERE/scenarios.sh u1"

echo
echo "== binario instalado (musl estatico)"
file /home/u/.local/bin/crewdeck
ldd /home/u/.local/bin/crewdeck 2>&1 | head -2
ls -l /home/u/.local/bin

bash "$HERE/scenarios.sh" root
as_u "bash $HERE/scenarios.sh u2"

echo
echo "================================================================== RESUMEN"
pass=$(grep -c '^PASS' /tmp/results.txt)
fail=$(grep -c '^FAIL' /tmp/results.txt)
echo "comprobaciones: $pass PASS, $fail FAIL"
grep '^FAIL' /tmp/results.txt || true
echo "/tmp/sudo.calls: $(wc -c < /tmp/sudo.calls) bytes"
[ "$fail" -eq 0 ] && [ ! -s /tmp/sudo.calls ]
