#!/bin/bash
# Is `not ok 31 a redirected cache folder...` there without the patch too? (Arch amd64 emulated, same as CI)
set -u
sed -i '/^\[options\]/a DisableSandbox\nDisableSandboxSyscalls\nDisableSandboxFilesystem' /etc/pacman.conf
pacman -Syu --noconfirm --needed bash bats git go make procps-ng python sqlite sudo util-linux >/tmp/pm.log 2>&1 || tail -5 /tmp/pm.log
useradd -m mole
cp -a /repo-ro /home/mole/Mole
chown -R mole:mole /home/mole/Mole
su mole -c 'cd ~/Mole && git config --global --add safe.directory ~/Mole && git checkout -q V0.8.0-linux && git log --oneline -1 && make build >/dev/null 2>&1; bats --tap --filter "redirected cache folder" tests/ 2>&1'
echo "--- same test at the crewdeck commit:"
su mole -c 'cd ~/Mole && git checkout -q crewdeck && git log --oneline -1 && bats --tap --filter "redirected cache folder" tests/ 2>&1'
