#!/bin/bash
# Same as upstream CI (.github/workflows/test.yml): archlinux container, user mole, make build, bats tests/.
set -u
sed -i '/^\[options\]/a DisableSandbox\nDisableSandboxSyscalls\nDisableSandboxFilesystem' /etc/pacman.conf
pacman -Syu --noconfirm --needed bash bats git go make procps-ng python shellcheck sqlite sudo util-linux >/tmp/pm.log 2>&1 || tail -5 /tmp/pm.log
useradd -m mole
cp -a /repo-ro /home/mole/Mole
chown -R mole:mole /home/mole/Mole
su mole -c 'cd ~/Mole && git config --global --add safe.directory ~/Mole && make build 2>&1 | tail -3'
echo "== bats --version: $(bats --version)  go: $(go version)"
su mole -c 'cd ~/Mole && bats --tap tests/ 2>&1' > /tmp/bats.out
tail -n 4 /tmp/bats.out
echo "== ok: $(grep -c '^ok ' /tmp/bats.out)  not ok: $(grep -c '^not ok ' /tmp/bats.out)"
grep '^not ok ' /tmp/bats.out
cp /tmp/bats.out /out/bats-arch-amd64.tap
