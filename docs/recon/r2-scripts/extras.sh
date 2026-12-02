#!/bin/bash
# Crewdeck R2: error / empty-state samples on a bare debian:bookworm (no apps, no flatpak), user u.
set -u
OUT="$1"; HOSTUID="${HOSTUID:-501}"; TMO=300
useradd -m u
su u -s /bin/bash -c "mkdir -p ~/work && cd /tmp && bash /src/install.sh --archive /dist/mole-0.8.0-linux-$(uname -m).tar.gz --sums /dist/SHA256SUMS.txt" >/dev/null 2>&1
cat > /tmp/sample.sh <<'EOS'
#!/bin/bash
OUT="$1"; TMO="$2"; slug="$3"; shift 3
d="$OUT/$slug"; mkdir -p "$d"
cd "$HOME/work" || exit 99
export PATH="$HOME/.local/bin:$PATH" MO_NO_OPLOG=1
printf '%s\n' "mo $*" > "$d/command.txt"
timeout "$TMO" mo "$@" </dev/null >"$d/notty.stdout" 2>"$d/notty.stderr"
echo $? > "$d/notty.exit"
q=$(printf '%q ' "$@")
TERM=xterm-256color script -qec "cd '$HOME/work' && MO_NO_OPLOG=1 timeout $TMO mo $q 2>'$d/tty.stderr'; echo \$? > '$d/tty.exit'" /dev/null </dev/null >"$d/tty.stdout"
echo "sample $slug: notty exit=$(cat "$d/notty.exit") tty exit=$(cat "$d/tty.exit" 2>/dev/null)"
EOS
chmod 755 /tmp/sample.sh
S() { su u -s /bin/bash -c "/tmp/sample.sh '$OUT' '$TMO' $*"; }
S x-uninstall-list-empty uninstall --list
S x-uninstall-dry-run-unknown uninstall --dry-run no-such-app
S x-uninstall-yes-no-name uninstall --yes
S x-analyze-json-missing-path analyze --json /nonexistent/path
S x-clean-unknown-flag clean --bogus
S x-version --version
chown -R "$HOSTUID" "$OUT"
