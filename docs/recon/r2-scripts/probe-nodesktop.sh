#!/bin/bash
# Does `mo uninstall --list` show packages that have no .desktop launcher (a server's packages)?
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq; apt-get install -y -qq jq tree xterm >/dev/null 2>&1
useradd -m u
su u -s /bin/bash -c "cd /tmp && bash /src/install.sh --archive /dist/mole-0.8.0-linux-$(uname -m).tar.gz --sums /dist/SHA256SUMS.txt" >/dev/null 2>&1
echo "installed explicitly: jq tree xterm. desktop files owned: $(dpkg -S /usr/share/applications/*.desktop 2>/dev/null | cut -d: -f1 | sort -u | tr '\n' ' ')"
su u -s /bin/bash -c 'cd ~ && MO_NO_OPLOG=1 ~/.local/bin/mo uninstall --list </dev/null'
echo "--- uninstall --dry-run jq:"
su u -s /bin/bash -c 'cd ~ && MO_NO_OPLOG=1 ~/.local/bin/mo uninstall --dry-run jq </dev/null; echo "[exit=$?]"' 2>&1
