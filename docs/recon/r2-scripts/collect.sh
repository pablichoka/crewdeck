#!/bin/bash
# Crewdeck R2: sample collector. Runs INSIDE a throwaway container (debian:bookworm or archlinux).
# usage: collect.sh <debian|arch> <outdir> [timeout-seconds]
# Root only provisions the image; every Mole call runs as the unprivileged user u.
set -u
DISTRO="$1"; OUT="$2"; TMO="${3:-300}"
HOSTUID="${HOSTUID:-501}"
export DEBIAN_FRONTEND=noninteractive
mkdir -p "$OUT"
log() { printf '[collect %s] %s\n' "$(date +%T)" "$*"; }

setup_debian() {
    log "apt: provisioning (container only)"
    # Keep downloaded .deb files, so apt-get autoclean has something to preview.
    rm -f /etc/apt/apt.conf.d/docker-clean
    apt-get update -qq
    apt-get install -y -qq sudo procps flatpak dbus ca-certificates xterm systemd >/dev/null 2>&1
    # With the package lists gone no cached .deb is downloadable any more: autoclean has candidates.
    rm -rf /var/lib/apt/lists/*
    useradd -m u
    JOURNALD=/lib/systemd/systemd-journald
}

setup_arch() {
    log "pacman: provisioning (container only)"
    # Docker Desktop on emulation: landlock sandbox cannot be set up.
    pacman --version | sed -n 2p
    sed -i '/^\[options\]/a DisableSandbox\nDisableSandboxSyscalls\nDisableSandboxFilesystem' /etc/pacman.conf
    pacman -Syu --noconfirm --needed sudo procps-ng flatpak dbus xterm pacman-contrib util-linux >/tmp/pacman.log 2>&1 || { log "PACMAN PROVISIONING FAILED"; tail -15 /tmp/pacman.log; }
    # Old versions for paccache -dk2 (synthetic: same package, three older version strings).
    local f; f=$(basename "$(ls /var/cache/pacman/pkg/xterm-*.pkg.tar.zst 2>/dev/null | head -1)")
    if [[ -n "$f" && "$f" != . ]]; then
        cd /var/cache/pacman/pkg
        local base="${f%.pkg.tar.zst}" arch ver rel stem
        arch="${base##*-}"; stem="${base%-*}"
        rel="${stem##*-}"; stem="${stem%-*}"; ver="${stem##*-}"; stem="${stem%-*}"
        for v in 1 2 3; do cp "$f" "${stem}-$((ver-v))-${rel}-${arch}.pkg.tar.zst"; done
        cd /
    fi
    useradd -m u
    JOURNALD=/usr/lib/systemd/systemd-journald
}

setup_$DISTRO

# A real journal with some bytes in it (journald started by hand, no systemd as PID 1); readable by group systemd-journal.
getent group systemd-journal >/dev/null && usermod -aG systemd-journal u
mkdir -p /var/log/journal
($JOURNALD >/tmp/journald.log 2>&1 &)
sleep 2
for i in 1 2 3; do echo "r2 line $i" | systemd-cat -t crewdeck-r2; done
sleep 1
chgrp -R systemd-journal /run/log/journal /var/log/journal 2>/dev/null; chmod -R g+rX /run/log/journal /var/log/journal 2>/dev/null
su u -s /bin/bash -c 'journalctl --disk-usage 2>&1 | head -2'

log "installing Mole 0.8.0 for $(uname -m) as u"
su u -s /bin/bash -c "cd /tmp && bash /src/install.sh --archive /dist/mole-0.8.0-linux-$(uname -m).tar.gz --sums /dist/SHA256SUMS.txt" 2>&1 | tail -4

log "user flatpak (flathub, user installation)"
# flatpak asks the system bus for parental-control data while installing; without a daemon the install aborts.
mkdir -p /run/dbus; rm -f /usr/share/dbus-1/system-services/org.freedesktop.Accounts.service; dbus-daemon --system --fork
su u -s /bin/bash -c '
dbus-run-session -- flatpak --user remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>&1 | tail -2
dbus-run-session -- flatpak --user install --noninteractive flathub com.chez.GrafX2 2>&1 | tail -5
flatpak --user list --app --columns=application,installation,size' > "$OUT/provision-flatpak.txt" 2>&1
tail -6 "$OUT/provision-flatpak.txt"

log "populating the home with disposable junk"
cat > /tmp/populate.sh <<'EOS'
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
su u -s /bin/bash -c 'bash /tmp/populate.sh'

# ------------------------------------------------------------------ environment facts
{
  echo "== date: $(date -u +%FT%TZ)"; echo "== uname: $(uname -a)"; echo "== id u: $(id u)"
  cat /etc/os-release
  echo "== mole VERSION: $(cat /home/u/.local/share/mole/VERSION)"
  echo "== bash: $(bash --version | head -1)"
  [[ "$DISTRO" == debian ]] && { dpkg -l | awk '/^ii/ {print $2" "$3}' | grep -E '^(bash|coreutils|findutils|grep|sed|mawk|gawk|util-linux|procps|flatpak|xterm|sudo|systemd|apt) ' ; }
  [[ "$DISTRO" == arch ]] && { pacman -Q bash coreutils findutils grep sed gawk util-linux procps-ng flatpak xterm sudo systemd pacman-contrib; }
} > "$OUT/environment.txt" 2>&1

# ------------------------------------------------------------------ the samples
cat > /tmp/sample.sh <<'EOS'
#!/bin/bash
# sample.sh <outdir> <timeout> <slug> <mo args...>   (as user u, from ~/work, never from ~/.local/share/mole)
OUT="$1"; TMO="$2"; slug="$3"; shift 3
d="$OUT/$slug"; mkdir -p "$d"
cd "$HOME/work" || exit 99
export PATH="$HOME/.local/bin:$PATH" MO_NO_OPLOG=1
printf '%s\n' "mo $*" > "$d/command.txt"
# --- without a TTY: stdin /dev/null, stdout and stderr to files
timeout "$TMO" mo "$@" </dev/null >"$d/notty.stdout" 2>"$d/notty.stderr"
echo $? > "$d/notty.exit"
# --- with a TTY: script(1) gives mo a pty; stderr is redirected inside, so it stays apart from stdout
q=$(printf '%q ' "$@")
TERM=xterm-256color script -qec "cd '$HOME/work' && MO_NO_OPLOG=1 timeout $TMO mo $q 2>'$d/tty.stderr'; echo \$? > '$d/tty.exit'" /dev/null </dev/null >"$d/tty.stdout"
echo "sample $slug: notty exit=$(cat "$d/notty.exit") tty exit=$(cat "$d/tty.exit" 2>/dev/null) bytes notty=$(wc -c <"$d/notty.stdout") tty=$(wc -c <"$d/tty.stdout")"
EOS
chmod 755 /tmp/sample.sh
S() { su u -s /bin/bash -c "/tmp/sample.sh '$OUT' '$TMO' $*"; }
S status-json status --json
S analyze-json-home analyze --json '$HOME'
S analyze-json analyze --json
S history-json history --json
S uninstall-list uninstall --list
S clean-dry-run clean --dry-run
S optimize-dry-run optimize --dry-run
S uninstall-dry-run-syspkg uninstall --dry-run xterm
S uninstall-dry-run-flatpak uninstall --dry-run com.chez.GrafX2
S purge-dry-run purge --dry-run

log "done; handing the files to uid $HOSTUID"
chown -R "$HOSTUID" "$OUT"
