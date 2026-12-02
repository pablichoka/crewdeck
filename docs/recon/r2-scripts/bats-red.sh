#!/bin/bash
# RED check: new tests against the unpatched sources (copy inside the container only).
set -euo pipefail
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq bats sqlite3 sudo procps python3 git >/dev/null
useradd -m mole
cp -a /repo-ro /home/mole/Mole
chown -R mole:mole /home/mole/Mole
su mole -c 'cd ~/Mole && git config --global --add safe.directory ~/Mole && git checkout -- lib/core/common.sh bin/clean.sh && git status --short && bats --tap --filter "MOLE_NO_SUDO" tests/ 2>&1 | grep -E "^(ok|not ok|1\.\.)"' || true
