#!/bin/bash
# Crewdeck R2: mo update / mo remove outside ~/.local/share/mole (debian:bookworm, --network none, user u).
# Recorders for curl, wget, git, go, sudo are first on PATH: any network or privilege attempt is written to /tmp/attempts.log.
set -u
OUT="$1"; HOSTUID="${HOSTUID:-501}"
export DEBIAN_FRONTEND=noninteractive
useradd -m u
mkdir -p /opt/rec
for c in curl wget git go sudo; do
  printf '#!/bin/sh\necho "%s $*" >> /tmp/attempts.log\nexit 1\n' "$c" > /opt/rec/$c; chmod 755 /opt/rec/$c
done
: > /tmp/attempts.log; chmod 666 /tmp/attempts.log

as_u() { su u -s /bin/bash -c "export PATH=/opt/rec:\$HOME/.local/bin:\$PATH MO_NO_OPLOG=1; cd ~/work 2>/dev/null || cd ~; $1"; }
snap() { su u -s /bin/bash -c 'cd ~ && find . -xdev \( -type f -o -type l -o -type d \) -printf "%p %y %m %s %l\n" | sort; find . -xdev -type f -exec sha256sum {} + | sort' > "$1"; }
step() { # $1 title, $2 command (as u, from the Crewdeck tree)
  echo; echo "### $1"; echo "\$ $2"
  : > /tmp/attempts.log
  as_u "timeout 60 $2 </dev/null 2>&1"; echo "[exit=$?]"
  echo "attempts (curl/wget/git/go/sudo): $(wc -l </tmp/attempts.log) $(cat /tmp/attempts.log | tr '\n' ';')"
}

su u -s /bin/bash -c 'mkdir -p ~/work && cd /tmp && bash /src/install.sh --archive /dist/mole-0.8.0-linux-aarch64.tar.gz --sums /dist/SHA256SUMS.txt' >/dev/null 2>&1
CD=/home/u/.local/share/crewdeck
su u -s /bin/bash -c "mkdir -p $CD && cp -a ~/.local/share/mole $CD/mole-0.8.0 && ln -s mole-0.8.0 $CD/current"

{
echo "# Crewdeck R2: mo update / mo remove from a Crewdeck-style tree ($CD/current), container --network none"
echo "# $(. /etc/os-release; echo "$PRETTY_NAME") $(uname -m), user $(id u), mole $(cat $CD/current/VERSION)"

echo; echo "################ A. Crewdeck-only machine: the official ~/.local/share/mole does not exist"
mv /home/u/.local/share/mole /home/u/.local/share/mole.official-aside     # container only; the official tree is moved out of the way
rm -f /home/u/.local/bin/mo /home/u/.local/bin/mole
snap /tmp/A.before
M=$CD/current/mo
step "update"                "$M update"
step "update --force"        "$M update --force"
step "update --nightly"      "$M update --nightly"
step "remove --dry-run"      "$M remove --dry-run"
step "remove --yes"          "$M remove --yes"
snap /tmp/A.after
echo; echo "### A. diff of the whole home (before vs after; empty = nothing changed anywhere, including $CD)"
diff /tmp/A.before /tmp/A.after && echo "(no differences)"
echo "### A. Crewdeck tree still intact: $(ls $CD/current | wc -l) entries, VERSION $(cat $CD/current/VERSION)"

echo; echo "################ B. A separate official Mole is installed in ~/.local/share/mole: Crewdeck's mo must not touch it"
mv /home/u/.local/share/mole.official-aside /home/u/.local/share/mole
su u -s /bin/bash -c 'mkdir -p ~/.local/bin && ln -sf ~/.local/share/mole/mole ~/.local/bin/mole && ln -sf ~/.local/share/mole/mole ~/.local/bin/mo'
snap /tmp/B.before
step "update"                "$M update"
step "update --nightly"      "$M update --nightly"
step "remove --yes"          "$M remove --yes"
snap /tmp/B.after
echo; echo "### B. diff of the whole home (before vs after)"
diff /tmp/B.before /tmp/B.after && echo "(no differences)"

echo; echo "################ C. CONTROL: the same commands from the official installed tree DO act (remove --dry-run lists what it would delete; update reaches for the network)"
M2=/home/u/.local/share/mole/mo
step "remove --dry-run (installed tree)" "$M2 remove --dry-run"
step "update (installed tree, no network)" "$M2 update"
} > "$OUT/mole-update-remove-inert.txt" 2>&1
chown -R "$HOSTUID" "$OUT"
grep -E '^(###|attempts|\[exit|\(no diff)' "$OUT/mole-update-remove-inert.txt"
