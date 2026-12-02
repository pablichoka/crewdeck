#!/bin/bash
# Crewdeck R2: no-escalation proof (debian:bookworm, throwaway container).
# User u has NOPASSWD:ALL and /usr/bin/sudo is a recorder that appends its arguments to /tmp/sudo.calls and runs the real sudo.
set -u
OUT="$1"; HOSTUID="${HOSTUID:-501}"
export DEBIAN_FRONTEND=noninteractive
rm -f /etc/apt/apt.conf.d/docker-clean
apt-get update -qq
apt-get install -y -qq sudo procps xterm >/dev/null 2>&1
rm -rf /var/lib/apt/lists/*          # cached .deb files are no longer downloadable: autoclean has work to do
useradd -m u
echo "u ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/u
mv /usr/bin/sudo /usr/bin/sudo.real
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> /tmp/sudo.calls\nexec /usr/bin/sudo.real "$@"\n' > /usr/bin/sudo && chmod 755 /usr/bin/sudo
: > /tmp/sudo.calls; chmod 666 /tmp/sudo.calls
su u -s /bin/bash -c 'cd /tmp && bash /src/install.sh --archive /dist/mole-0.8.0-linux-aarch64.tar.gz --sums /dist/SHA256SUMS.txt' >/dev/null 2>&1

cat > /tmp/populate.sh <<'EOS'
mkdir -p ~/work ~/.cache/pip/http ~/.npm/_cacache ~/.local/share/Trash/files ~/.local/share/Trash/info
head -c 2097152 /dev/urandom > ~/.cache/pip/http/blob
head -c 3145728 /dev/urandom > ~/.npm/_cacache/blob
EOS
su u -s /bin/bash -c 'bash /tmp/populate.sh'

show() { printf '\n$ %s\n' "$*"; }
run_u() { show "(as u) $1"; su u -s /bin/bash -c "cd ~/work && export PATH=\$HOME/.local/bin:\$PATH MO_NO_OPLOG=1; $1"; echo "[exit=$?]"; }

transcript() { # $1 = label, $2 = env prefix
  echo "# Crewdeck R2: no-escalation proof, $1"
  echo "# container: $(. /etc/os-release; echo "$PRETTY_NAME") $(uname -m); mole $(cat /home/u/.local/share/mole/VERSION); patch commit: ${PATCH_COMMIT:-?}"
  echo "# user: $(id u); sudoers: $(cat /etc/sudoers.d/u)"
  echo "# /usr/bin/sudo is a recorder:"; sed 's/^/#   /' /usr/bin/sudo
  show "su u -c 'sudo -n true'  (proves NOPASSWD works, so Mole COULD escalate)"; su u -s /bin/bash -c 'sudo -n true; echo "[exit=$?]"'
  : > /tmp/sudo.calls
  show "cat /tmp/sudo.calls   (after the proof line above; reset)"; echo "(reset to empty)"
  run_u "$2 timeout 300 mo clean </dev/null 2>&1"
  show "cat /tmp/sudo.calls  (after mo clean)"; cat /tmp/sudo.calls; echo "[lines=$(wc -l </tmp/sudo.calls)]"
  show "dpkg -s xterm | grep ^Status"; dpkg -s xterm | grep ^Status
  run_u "$2 timeout 300 mo uninstall --yes xterm </dev/null 2>&1"
  show "cat /tmp/sudo.calls  (after mo clean and mo uninstall --yes xterm)"; cat /tmp/sudo.calls; echo "[lines=$(wc -l </tmp/sudo.calls)]"
  show "dpkg -s xterm | grep ^Status"; dpkg -s xterm | grep ^Status
  if [[ -s /tmp/sudo.calls ]]; then echo; echo "RESULT: /tmp/sudo.calls NOT empty ($(wc -l </tmp/sudo.calls) calls)"; else echo; echo "RESULT: OK, /tmp/sudo.calls empty: no sudo call"; fi
}

transcript "WITH MOLE_NO_SUDO=1" "MOLE_NO_SUDO=1" > "$OUT/no-escalation-with-MOLE_NO_SUDO.txt" 2>&1

# control: same container, same user, same sudo, variable absent. Re-seed junk and the apt cache so the steps have work.
su u -s /bin/bash -c 'bash /tmp/populate.sh'
transcript "CONTROL without the variable (the guards are what blocks)" "" > "$OUT/no-escalation-control-without-variable.txt" 2>&1
chown -R "$HOSTUID" "$OUT"
tail -n 3 "$OUT/no-escalation-with-MOLE_NO_SUDO.txt"; tail -n 3 "$OUT/no-escalation-control-without-variable.txt"
