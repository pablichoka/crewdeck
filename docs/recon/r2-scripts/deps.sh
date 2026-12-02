#!/bin/bash
# Crewdeck R2: which packages does Mole need on the machine? (debian:bookworm or archlinux, user u, no Mole call as root)
# usage: deps.sh <debian|arch> <outdir>
# Stage 0: the bare image. Stage 1: + procps. Stage 2: + sqlite3 fontconfig (systemd, flatpak).
# Every stage runs: status --json, analyze --json ~, clean --dry-run, optimize --dry-run, uninstall --list, purge --dry-run.
# BASH_ENV logs every command a Mole script tried to run and could not find.
set -u
DISTRO="$1"; OUT="$2"; HOSTUID="${HOSTUID:-501}"
export DEBIAN_FRONTEND=noninteractive
mkdir -p "$OUT"
if [[ "$DISTRO" == arch ]]; then
  sed -i '/^\[options\]/a DisableSandbox\nDisableSandboxSyscalls\nDisableSandboxFilesystem' /etc/pacman.conf
  pm_install() { pacman -Syu --noconfirm --needed "$@" >/tmp/pm.log 2>&1 || tail -5 /tmp/pm.log; }
  P1="procps-ng"; P2="sqlite fontconfig flatpak"; P3="strace"
else
  pm_install() { apt-get update -qq; apt-get install -y -qq "$@" >/dev/null 2>&1; }
  P1="procps"; P2="sqlite3 fontconfig systemd flatpak"; P3="strace"
fi
useradd -m u
printf 'command_not_found_handle() { echo "$1" >> /tmp/missing-commands.log; return 127; }\n' > /opt-missing.sh
chmod 644 /opt-missing.sh; : > /tmp/missing-commands.log; chmod 666 /tmp/missing-commands.log
cat > /tmp/populate.sh <<'EOS'
mkdir -p ~/work ~/.cache/pip/http ~/.npm/_cacache ~/.cache/thumbnails/normal ~/.cache/go-build/00 ~/.local/share/Trash/files ~/.local/share/Trash/info ~/Projects/webapp/node_modules/dep
head -c 2097152 /dev/urandom > ~/.cache/pip/http/blob; head -c 3145728 /dev/urandom > ~/.npm/_cacache/blob
head -c 1048576 /dev/urandom > ~/.cache/thumbnails/normal/t.png; head -c 1048576 /dev/urandom > ~/.cache/go-build/00/obj
head -c 2097152 /dev/urandom > ~/.local/share/Trash/files/old.iso
printf '[Trash Info]\nPath=/home/u/old.iso\nDeletionDate=2026-10-01T10:00:00\n' > ~/.local/share/Trash/info/old.iso.trashinfo
echo '{}' > ~/Projects/webapp/package.json; head -c 4194304 /dev/urandom > ~/Projects/webapp/node_modules/dep/index.bin
touch -d '30 days ago' ~/Projects/webapp/node_modules/dep/index.bin ~/Projects/webapp/node_modules/dep ~/Projects/webapp/node_modules ~/Projects/webapp/package.json ~/Projects/webapp
EOS
su u -s /bin/bash -c "cd /tmp && bash /src/install.sh --archive /dist/mole-0.8.0-linux-$(uname -m).tar.gz --sums /dist/SHA256SUMS.txt" >/dev/null 2>&1
su u -s /bin/bash -c 'bash /tmp/populate.sh'

stage() { # $1 = name
  local s="$1" d="$OUT/$1"; mkdir -p "$d"; : > /tmp/missing-commands.log
  for cmd in "status --json" "analyze --json /home/u" "clean --dry-run" "optimize --dry-run" "uninstall --list" "purge --dry-run"; do
    local slug; slug=$(echo "$cmd" | tr ' /' '__')
    su u -s /bin/bash -c "export PATH=\$HOME/.local/bin:\$PATH MO_NO_OPLOG=1 BASH_ENV=/opt-missing.sh; cd ~/work; timeout 300 mo $cmd </dev/null >$d/$slug.out 2>$d/$slug.err; echo \$? > $d/$slug.exit"
  done
  sort -u /tmp/missing-commands.log > "$d/missing-commands.txt"
  echo "[$s] exits: $(cat $d/*.exit | tr '\n' ' ') | missing-command log: $(tr '\n' ' ' < $d/missing-commands.txt)"
}

echo "== bare image has: $(for c in bash awk sed grep find du df stat sort tar gzip script timeout xargs mktemp flock getent id hostname uname lsblk ps pgrep curl sudo python3 sqlite3 fc-cache systemctl journalctl git; do command -v $c >/dev/null && printf '%s ' $c; done)"
echo "== bare image lacks: $(for c in bash awk sed grep find du df stat sort tar gzip script timeout xargs mktemp flock getent id hostname uname lsblk ps pgrep curl sudo python3 sqlite3 fc-cache systemctl journalctl git; do command -v $c >/dev/null || printf '%s ' $c; done)"
stage 0-bare
pm_install $P1
stage 1-procps
pm_install $P2
stage 2-sqlite-fontconfig-flatpak

# which commands does Mole really execute? strace every `mo` call on the provisioned image
pm_install $P3
: > /tmp/exec.all; chmod 666 /tmp/exec.all
for cmd in "status --json" "analyze --json /home/u" "clean --dry-run" "optimize --dry-run" "uninstall --list" "purge --dry-run" "history --json"; do
  su u -s /bin/bash -c "export PATH=\$HOME/.local/bin:\$PATH MO_NO_OPLOG=1; cd ~/work; timeout 300 strace -f -qq -e trace=execve -o /tmp/exec.one mo $cmd </dev/null >/dev/null 2>&1; cat /tmp/exec.one >> /tmp/exec.all"
done
grep -oE 'execve\("[^"]+"' /tmp/exec.all | sed 's/execve("//; s/"$//' | sort | uniq -c | sort -rn > "$OUT/executed-binaries.txt"
echo "== executed binaries (count path): $(wc -l < $OUT/executed-binaries.txt)"
while read -r n p; do
  [[ -e "$p" ]] || continue
  if [[ "$DISTRO" == arch ]]; then pk=$(pacman -Qoq "$(readlink -f "$p")" 2>/dev/null || pacman -Qoq "$p" 2>/dev/null)
  else pk=$(dpkg -S "$(readlink -f "$p")" 2>/dev/null | head -1 | cut -d: -f1); [[ -z "$pk" ]] && pk=$(dpkg -S "$p" 2>/dev/null | head -1 | cut -d: -f1); fi
  printf '%s\t%s\n' "${pk:-(no package: Mole itself or the home)}" "$p"
done < "$OUT/executed-binaries.txt" | sort > "$OUT/executed-binaries-by-package.txt"
if [[ "$DISTRO" == arch ]]; then pacman -Q bash coreutils findutils grep sed gawk util-linux procps-ng sqlite fontconfig systemd flatpak sudo tar gzip 2>/dev/null > "$OUT/package-versions.txt"
else dpkg -l | awk '/^ii/ {print $2" "$3}' | grep -E '^(bash|coreutils|findutils|grep|sed|mawk|gawk|util-linux|procps|libc-bin|debianutils|sqlite3|fontconfig|systemd|flatpak|sudo|apt|dpkg|tar|gzip) ' > "$OUT/package-versions.txt"; fi
chown -R "$HOSTUID" "$OUT"
cut -f1 "$OUT/executed-binaries-by-package.txt" | sort | uniq -c
