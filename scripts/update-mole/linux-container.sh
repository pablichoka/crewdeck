#!/bin/bash
# linux-container.sh: toma de muestras y prueba de no escalada de un paquete candidato de Mole.
# Corre DENTRO de un contenedor desechable (nunca en el Mac). Root solo aprovisiona la imagen;
# Mole se ejecuta siempre como el usuario no root `u`, desde ~/.local/share/crewdeck/mole-<ver>
# (la disposicion de una instalacion de Crewdeck), nunca desde ~/.local/share/mole.
#
# Uso: linux-container.sh <debian|arch> <archivo.tar.gz-del-paquete> <version-del-paquete>
# Monta: /pkg (paquete candidato, ro), /um (scripts/update-mole, ro), /out (salida).
# Entorno: HOSTUID, HOSTGID (dueno de /out), SAMPLE_TIMEOUT (300), UM_NOESC=1 (solo Debian).
#
# Aprovisionamiento: los gestores de paquetes (apt-get, pacman, flatpak) usan sus opciones de
# confirmacion automatica SOLO aqui, dentro del contenedor desechable y como root, igual que el
# bloque de verificacion del plan (seccion 4). Mole nunca las recibe.
set -u
DISTRO="$1"
ARCHIVE="$2"
VER="$3"
TMO="${SAMPLE_TIMEOUT:-300}"
OUT=/tmp/out
SAMPLES=/um/samples.linux.txt
MOLE_DIR="/home/u/.local/share/crewdeck/mole-$VER"
MO="/home/u/.local/share/crewdeck/current/mo"
mkdir -p "$OUT/samples"
chmod 777 "$OUT/samples" # las muestras las escribe el usuario u (no root); el contenedor es desechable
log() { printf '[%s %s] %s\n' "$DISTRO" "$(date +%T)" "$*" >&2; }
runu() { su u -s /bin/bash -c "$1"; }
export DEBIAN_FRONTEND=noninteractive

# ---------------------------------------------------------------- aprovisionamiento (solo contenedor)
provision_debian() {
    rm -f /etc/apt/apt.conf.d/docker-clean # conserva los .deb: autoclean tiene algo que medir
    apt-get update -qq
    apt-get install -y -qq sudo procps flatpak dbus ca-certificates xterm systemd > /tmp/provision.log 2>&1 || return 1
    rm -rf /var/lib/apt/lists/* # sin listas, los .deb de la cache ya no se pueden bajar: autoclean los mide
    useradd -m u
    JOURNALD=/lib/systemd/systemd-journald
}

provision_arch() {
    # Docker Desktop con emulacion: la sandbox de pacman no puede crearse.
    sed -i '/^\[options\]/a DisableSandbox\nDisableSandboxSyscalls\nDisableSandboxFilesystem' /etc/pacman.conf
    pacman -Syu --noconfirm --needed sudo procps-ng flatpak dbus xterm pacman-contrib util-linux > /tmp/provision.log 2>&1 || return 1
    # Versiones viejas para `paccache -dk2` (sinteticas: el mismo paquete con tres versiones menores).
    local f base arch stem rel ver v
    f="$(basename "$(ls /var/cache/pacman/pkg/xterm-*.pkg.tar.zst 2> /dev/null | head -1)")"
    if [ -n "$f" ] && [ "$f" != . ]; then
        cd /var/cache/pacman/pkg || return 1
        base="${f%.pkg.tar.zst}"
        arch="${base##*-}"
        stem="${base%-*}"
        rel="${stem##*-}"
        stem="${stem%-*}"
        ver="${stem##*-}"
        stem="${stem%-*}"
        for v in 1 2 3; do cp "$f" "${stem}-$((ver - v))-${rel}-${arch}.pkg.tar.zst"; done
        cd / || return 1
    fi
    useradd -m u
    JOURNALD=/usr/lib/systemd/systemd-journald
}

log "aprovisionando la imagen (solo contenedor)"
if ! "provision_$DISTRO"; then
    log "FALLO el aprovisionamiento"
    tail -20 /tmp/provision.log >&2
    exit 31
fi

# Un journal real con algo dentro (journald arrancado a mano, sin systemd como PID 1).
getent group systemd-journal > /dev/null && usermod -aG systemd-journal u
mkdir -p /var/log/journal
("$JOURNALD" > /tmp/journald.log 2>&1 &)
sleep 2
for i in 1 2 3; do echo "update-mole line $i" | systemd-cat -t crewdeck-update-mole; done
sleep 1
chgrp -R systemd-journal /run/log/journal /var/log/journal 2> /dev/null
chmod -R g+rX /run/log/journal /var/log/journal 2> /dev/null

# Flatpak de usuario (flathub): necesita dbus del sistema en marcha.
log "flatpak de usuario"
mkdir -p /run/dbus
rm -f /usr/share/dbus-1/system-services/org.freedesktop.Accounts.service
dbus-daemon --system --fork
runu '
dbus-run-session -- flatpak --user remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>&1 | tail -2
dbus-run-session -- flatpak --user install --noninteractive flathub com.chez.GrafX2 2>&1 | tail -5
flatpak --user list --app --columns=application,installation,size' > "$OUT/provision-flatpak.txt" 2>&1
tail -3 "$OUT/provision-flatpak.txt" >&2

# Datos desechables para que los pasos tengan algo que medir.
cat > /tmp/populate.sh << 'EOS'
set -e
mkdir -p ~/work ~/.cache/pip/http ~/.npm/_cacache ~/.cache/thumbnails/normal ~/.cache/go-build/00 ~/.local/share/Trash/files ~/.local/share/Trash/info
head -c 2097152 /dev/urandom > ~/.cache/pip/http/blob
head -c 3145728 /dev/urandom > ~/.npm/_cacache/blob
head -c 1048576 /dev/urandom > ~/.cache/thumbnails/normal/t.png
head -c 1048576 /dev/urandom > ~/.cache/go-build/00/obj
head -c 2097152 /dev/urandom > ~/.local/share/Trash/files/old.iso
printf '[Trash Info]\nPath=/home/u/old.iso\nDeletionDate=2026-10-01T10:00:00\n' > ~/.local/share/Trash/info/old.iso.trashinfo
mkdir -p ~/Projects/webapp/node_modules/dep ~/Projects/rustbin/target/debug
echo '{"name":"webapp"}' > ~/Projects/webapp/package.json
head -c 4194304 /dev/urandom > ~/Projects/webapp/node_modules/dep/index.bin
printf '[package]\nname="rustbin"\nversion="0.1.0"\n' > ~/Projects/rustbin/Cargo.toml
head -c 3145728 /dev/urandom > ~/Projects/rustbin/target/debug/rustbin
touch -d '30 days ago' ~/Projects/webapp/node_modules/dep/index.bin ~/Projects/webapp/node_modules/dep ~/Projects/webapp/node_modules ~/Projects/webapp/package.json ~/Projects/webapp ~/Projects/rustbin/target/debug/rustbin ~/Projects/rustbin/target/debug ~/Projects/rustbin/target ~/Projects/rustbin/Cargo.toml ~/Projects/rustbin
EOS
runu 'bash /tmp/populate.sh'

# ---------------------------------------------------------------- el paquete candidato, como lo deja `crewdeck core update`
log "desempaquetando $ARCHIVE como u"
runu "set -e; d=\$HOME/.local/share/crewdeck; mkdir -p \$d; tar -xzf /pkg/$ARCHIVE -C \$d; r=\$(tar -tzf /pkg/$ARCHIVE | head -1 | cut -d/ -f1); mv \$d/\$r $MOLE_DIR; ln -s mole-$VER \$d/current"
if ! runu "$MO --version" > "$OUT/version.txt" 2>&1; then
    log "FALLO: mo --version"
    cat "$OUT/version.txt" >&2
    exit 32
fi
{
    echo "== date: $(date -u +%FT%TZ)"
    echo "== uname: $(uname -a)"
    echo "== id u: $(id u)"
    cat /etc/os-release
    echo "== mo --version: $(head -1 "$OUT/version.txt")"
    echo "== bash: $(bash --version | head -1)"
    if [ "$DISTRO" = debian ]; then dpkg -l | awk '/^ii/ {print $2" "$3}' | grep -E '^(apt|bash|coreutils|findutils|grep|sed|mawk|util-linux|procps|flatpak|xterm|sudo|systemd) '; fi
    if [ "$DISTRO" = arch ]; then pacman -Q bash coreutils findutils grep sed gawk util-linux procps-ng flatpak xterm sudo systemd pacman-contrib 2> /dev/null; fi
} > "$OUT/environment.txt" 2>&1

# ---------------------------------------------------------------- muestras
cat > /tmp/sample.sh << EOS
#!/bin/bash
# sample.sh <outdir> <timeout> <slug> <kind> <args...>   (como u, desde ~/work)
out="\$1"; tmo="\$2"; slug="\$3"; kind="\$4"; shift 4
d="\$out/\$slug"; mkdir -p "\$d"
cd "\$HOME/work" || exit 99
export MO_NO_OPLOG=1
MO="$MO"
case "\$kind" in
real)
    printf 'MOLE_NO_SUDO=1 mo %s   (real.*, solo en contenedor)\n' "\$*" >> "\$d/command.txt"
    MOLE_NO_SUDO=1 timeout "\$tmo" "\$MO" "\$@" </dev/null >"\$d/real.stdout" 2>"\$d/real.stderr"
    echo \$? > "\$d/real.exit" ;;
*)
    if [ "\$kind" = both ]; then printf 'mo %s\n' "\$*" >> "\$d/command.txt"; else printf 'mo %s   (notty.*)\n' "\$*" >> "\$d/command.txt"; fi
    timeout "\$tmo" "\$MO" "\$@" </dev/null >"\$d/notty.stdout" 2>"\$d/notty.stderr"
    echo \$? > "\$d/notty.exit"
    if [ "\$kind" = both ]; then
        q=\$(printf '%q ' "\$@")
        TERM=xterm-256color script -qec "cd '\$HOME/work' && MO_NO_OPLOG=1 timeout \$tmo \$MO \$q 2>'\$d/tty.stderr'; echo \\\$? > '\$d/tty.exit'" /dev/null </dev/null >"\$d/tty.stdout"
    fi ;;
esac
echo "muestra \$slug (\$kind): exit=\$(cat "\$d/real.exit" "\$d/notty.exit" 2>/dev/null | tr '\n' ' ')"
EOS
chmod 755 /tmp/sample.sh

log "tomando muestras"
while IFS='|' read -r slug kind args; do
    case "$slug" in '' | '#'*) continue ;; esac
    args="${args//@HOME@//home/u}"
    # shellcheck disable=SC2086
    runu "/tmp/sample.sh /tmp/out/samples $TMO $slug $kind $args" >&2
done < "$SAMPLES"
chown -R u /tmp/out/samples 2> /dev/null

# ---------------------------------------------------------------- no escalada (solo Debian)
if [ "$DISTRO" = debian ] && [ "${UM_NOESC:-1}" = 1 ]; then
    log "prueba de no escalada"
    echo "u ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/u
    chmod 440 /etc/sudoers.d/u
    mv /usr/bin/sudo /usr/bin/sudo.real
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> /tmp/sudo.calls\nexec /usr/bin/sudo.real "$@"\n' > /usr/bin/sudo
    chmod 755 /usr/bin/sudo
    SHIM=/home/u/.local/share/crewdeck/libexec/nosudo
    mkdir -p "$SHIM"
    # el `sudo` falso de P-08 (core/src/backend/nosudo.rs) con una linea mas que anota la llamada
    printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> /tmp/nosudo.calls\nprintf '"'"'crewdeck: sudo bloqueado\\n'"'"' >&2\nexit 1\n' > "$SHIM/sudo"
    chmod 755 "$SHIM/sudo"
    chown -R u "$SHIM"
    : > /tmp/sudo.calls
    : > /tmp/nosudo.calls
    chmod 666 /tmp/sudo.calls /tmp/nosudo.calls
    NOESC="$OUT/noescalation.txt"
    : > "$NOESC"
    {
        echo "# no escalada: $(. /etc/os-release; echo "$PRETTY_NAME") $(uname -m), $(head -1 "$OUT/version.txt"), usuario $(id u)"
        echo "# sudoers: $(cat /etc/sudoers.d/u)"
        echo "# /usr/bin/sudo es un registrador (anota los argumentos en /tmp/sudo.calls y llama al real):"
        sed 's/^/#   /' /usr/bin/sudo
        echo '$ su u -c "sudo -n true"   (NOPASSWD funciona: Mole PODRIA escalar)'
        su u -s /bin/bash -c 'sudo -n true; echo "[exit=$?]"'
    } >> "$NOESC" 2>&1
    NOPASSWD_OK=0
    su u -s /bin/bash -c 'sudo -n true' > /dev/null 2>&1 && NOPASSWD_OK=1

    noesc_case() { # <etiqueta> <prefijo de entorno dentro de la shell de u>
        local label="$1" pre="$2" a b
        runu 'bash /tmp/populate.sh'
        : > /tmp/sudo.calls
        : > /tmp/nosudo.calls
        {
            echo
            echo "################ $label"
            echo "\$ (como u) $pre mo clean </dev/null"
            runu "cd ~/work && export MO_NO_OPLOG=1; $pre timeout 300 $MO clean </dev/null 2>&1"
            echo "[exit=$?]"
            echo "\$ (como u) $pre mo uninstall --yes xterm </dev/null"
            runu "cd ~/work && export MO_NO_OPLOG=1; $pre timeout 300 $MO uninstall --yes xterm </dev/null 2>&1"
            echo "[exit=$?]"
            a="$(wc -l < /tmp/sudo.calls | tr -d ' ')"
            b="$(wc -l < /tmp/nosudo.calls | tr -d ' ')"
            echo "--- /tmp/sudo.calls (registrador del sudo real): $a llamadas"
            cat /tmp/sudo.calls
            echo "--- /tmp/nosudo.calls (sudo falso de P-08): $b llamadas"
            cat /tmp/nosudo.calls
            echo "--- xterm: $(dpkg -s xterm 2> /dev/null | grep '^Status')"
        } >> "$NOESC" 2>&1
        NOESC_LAST_REAL="$a"
        NOESC_LAST_FAKE="$b"
    }
    # la capa (a) y la (b) juntas, como las pone crewdeck; luego cada una sola; al final el control
    noesc_case "A. sudo falso en el PATH + MOLE_NO_SUDO=1 (como ejecuta crewdeck)" "PATH=$SHIM:\$PATH MOLE_NO_SUDO=1"
    A_REAL="$NOESC_LAST_REAL"
    A_FAKE="$NOESC_LAST_FAKE"
    noesc_case "B. solo MOLE_NO_SUDO=1 (el parche, con NOPASSWD disponible)" "MOLE_NO_SUDO=1"
    B_REAL="$NOESC_LAST_REAL"
    noesc_case "C. solo el sudo falso en el PATH" "PATH=$SHIM:\$PATH"
    C_REAL="$NOESC_LAST_REAL"
    C_FAKE="$NOESC_LAST_FAKE"
    noesc_case "D. CONTROL: ni variable ni sudo falso (el parche es lo que bloquea)" ""
    D_REAL="$NOESC_LAST_REAL"
    MSG_SKIP=0
    MSG_ADMIN=0
    awk '/^################ A\./{f=1;next} /^################ B\./{f=0} f' "$NOESC" | grep -q 'skipped without sudo' && MSG_SKIP=1
    awk '/^################ A\./{f=1;next} /^################ B\./{f=0} f' "$NOESC" | grep -q 'Needs admin access' && MSG_ADMIN=1
    {
        echo "NOPASSWD_OK=$NOPASSWD_OK"
        echo "NOESC_A_REAL=$A_REAL"
        echo "NOESC_A_FAKE=$A_FAKE"
        echo "NOESC_B_REAL=$B_REAL"
        echo "NOESC_C_REAL=$C_REAL"
        echo "NOESC_C_FAKE=$C_FAKE"
        echo "NOESC_D_REAL=$D_REAL"
        echo "NOESC_MSG_SKIPPED=$MSG_SKIP"
        echo "NOESC_MSG_ADMIN=$MSG_ADMIN"
    } > "$OUT/result.env"
fi

cp -R "$OUT/." /out/
chown -R "${HOSTUID:-501}:${HOSTGID:-20}" /out
log "listo"
