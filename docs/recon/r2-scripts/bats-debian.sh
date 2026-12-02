#!/bin/bash
# Runs inside golang:1.26.10-bookworm (root only to install packages; tests run as user mole).
set -euo pipefail
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq bats shellcheck sqlite3 sudo procps python3 make git util-linux >/dev/null
useradd -m mole
cp -a /repo-ro /home/mole/Mole
chown -R mole:mole /home/mole/Mole
cd /home/mole/Mole
su mole -c 'cd ~/Mole && git config --global --add safe.directory ~/Mole && export PATH=/usr/local/go/bin:$PATH && make build 2>&1 | tail -3'
echo "== bats --version: $(bats --version)"
su mole -c 'cd ~/Mole && export PATH=/usr/local/go/bin:$PATH && bats --tap tests/ 2>&1' > /tmp/bats.out || true
tail -5 /tmp/bats.out
echo "== ok: $(grep -c '^ok ' /tmp/bats.out)  not ok: $(grep -c '^not ok ' /tmp/bats.out)"
grep '^not ok ' /tmp/bats.out || true
cp /tmp/bats.out /out/bats-$1.tap
