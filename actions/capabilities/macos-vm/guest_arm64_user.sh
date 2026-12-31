#!/bin/sh
# Runs as root in the fetched arm64 system: makes the user `runner` with passwordless
# sudo and turns sleep off, as guest_first.sh does in the x64 system.
#
# The password is no secret: ssh is reached from the host's 127.0.0.1 only, and
# boot_macos_vm.sh turns the password login off.
set -e
sysadminctl -addUser runner -fullName runner -password runner -home /Users/runner -admin
createhomedir -c -u runner
mkdir -p /etc/sudoers.d
echo 'runner ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/runner
chmod 440 /etc/sudoers.d/runner
pmset -a sleep 0 displaysleep 0 disksleep 0
