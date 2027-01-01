#!/bin/sh
# Runs as root in the pulled arm64 system: makes the user `runner` with passwordless
# sudo and turns sleep off, as guest_first.sh does in the x64 system.
#
# The password is no secret: ssh is reached from the host's 127.0.0.1 only, and
# boot_macos_vm.sh turns the password login off.
# SETUP_ROOT is for the offline test: a folder put before the system's own.
root="${SETUP_ROOT:-}"
set -e
# Cirrus Labs' images with tools make /Users/runner a link to /Users/admin, for actions that
# have that path in them. The new user would get admin's home, and could not write to it.
# The vanilla images have no such link.
if [ -L "$root/Users/runner" ]; then rm "$root/Users/runner"; fi
sysadminctl -addUser runner -fullName runner -password runner -home /Users/runner -admin
createhomedir -c -u runner
mkdir -p "$root/etc/sudoers.d"
echo 'runner ALL=(ALL) NOPASSWD: ALL' > "$root/etc/sudoers.d/runner"
chmod 440 "$root/etc/sudoers.d/runner"
pmset -a sleep 0 displaysleep 0 disksleep 0
