#!/bin/bash
# Crewdeck R2: real (non dry-run) clean/uninstall labels on Arch x86_64 (emulated), user u, in a throwaway container.
set -u
OUT="$1"; HOSTUID="${HOSTUID:-501}"
sed -i '/^\[options\]/a DisableSandbox\nDisableSandboxSyscalls\nDisableSandboxFilesystem' /etc/pacman.conf
pacman -Syu --noconfirm --needed sudo procps-ng xterm pacman-contrib util-linux >/tmp/pacman.log 2>&1 || tail -5 /tmp/pacman.log
cd /var/cache/pacman/pkg
f=$(ls xterm-*.pkg.tar.zst | head -1); base="${f%.pkg.tar.zst}"; arch="${base##*-}"; stem="${base%-*}"; rel="${stem##*-}"; stem="${stem%-*}"; ver="${stem##*-}"; stem="${stem%-*}"
for v in 1 2 3; do cp "$f" "${stem}-$((ver-v))-${rel}-${arch}.pkg.tar.zst"; done
cd /
useradd -m u; getent group systemd-journal >/dev/null && usermod -aG systemd-journal u
mkdir -p /var/log/journal; (/usr/lib/systemd/systemd-journald >/dev/null 2>&1 &); sleep 2
for i in 1 2 3; do echo "r2 line $i" | systemd-cat -t crewdeck-r2; done; sleep 1
chgrp -R systemd-journal /run/log/journal /var/log/journal 2>/dev/null; chmod -R g+rX /run/log/journal /var/log/journal 2>/dev/null
su u -s /bin/bash -c "cd /tmp && bash /src/install.sh --archive /dist/mole-0.8.0-linux-x86_64.tar.gz --sums /dist/SHA256SUMS.txt" >/dev/null 2>&1
su u -s /bin/bash -c 'mkdir -p ~/work ~/.cache/pip/http; head -c 2097152 /dev/urandom > ~/.cache/pip/http/blob'
run_u() { echo; echo "\$ (as u) $1"; su u -s /bin/bash -c "cd ~/work && export PATH=\$HOME/.local/bin:\$PATH MO_NO_OPLOG=1; $1"; echo "[exit=$?]"; }
{
echo "# Crewdeck R2: Arch x86_64 real-run labels. $(. /etc/os-release; echo "$PRETTY_NAME") $(uname -m); mole $(cat /home/u/.local/share/mole/VERSION)"
echo; echo "######## 1. user u WITHOUT sudo rights, no TTY: Mole's own behaviour"
run_u "timeout 300 mo clean </dev/null 2>&1"
run_u "timeout 300 mo uninstall --yes xterm </dev/null 2>&1"

echo; echo "######## 2. user u with NOPASSWD:ALL + recorder, MOLE_NO_SUDO=1 (patch)"
echo "u ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/u
mv /usr/bin/sudo /usr/bin/sudo.real
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> /tmp/sudo.calls\nexec /usr/bin/sudo.real "$@"\n' > /usr/bin/sudo; chmod 755 /usr/bin/sudo
: > /tmp/sudo.calls; chmod 666 /tmp/sudo.calls
run_u "MOLE_NO_SUDO=1 timeout 300 mo clean </dev/null 2>&1"
run_u "MOLE_NO_SUDO=1 timeout 300 mo uninstall --yes xterm </dev/null 2>&1"
echo; echo "/tmp/sudo.calls after section 2: [lines=$(wc -l </tmp/sudo.calls)]"; cat /tmp/sudo.calls
echo "pacman -Q xterm: $(pacman -Q xterm)"

echo; echo "######## 3. CONTROL: same user, no variable (the patch is what blocks)"
su u -s /bin/bash -c 'head -c 2097152 /dev/urandom > ~/.cache/pip/http/blob'
: > /tmp/sudo.calls
run_u "timeout 300 mo clean </dev/null 2>&1"
echo; echo "/tmp/sudo.calls after section 3 (clean only): [lines=$(wc -l </tmp/sudo.calls)]"; cat /tmp/sudo.calls
} > "$OUT/arch-real-run-labels.txt" 2>&1
chown -R "$HOSTUID" "$OUT"
grep -E '^(#|/tmp/sudo|\[exit|pacman -Q)' "$OUT/arch-real-run-labels.txt"
