#!/bin/sh
# Runs once as root at the installed system's first start: makes the user `runner` with
# passwordless sudo, turns sleep off and ssh on, and posts the guest's host key.
#
# launchd starts it (guest_first.plist); it removes that job at its end. The password is
# no secret: ssh is reached from the host's 127.0.0.1 only, and boot_macos_vm.sh turns
# the password login off.
# SETUP_ROOT is for the offline test: a folder put before the system's own.
root="${SETUP_ROOT:-}"
H=http://10.0.2.2:8000
exec > "$root/var/log/setup-first.log" 2>&1
set -x
post() {
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    if curl -sf --max-time 30 --data-binary "@$1" "$H/$2" > /dev/null; then return 0; fi # passes: the host has it
    sleep 5
  done
  return 1
}

sysadminctl -addUser runner -fullName runner -password runner -home /Users/runner -admin
createhomedir -c -u runner
mkdir -p "$root/etc/sudoers.d"
echo 'runner ALL=(ALL) NOPASSWD: ALL' > "$root/etc/sudoers.d/runner"
chmod 440 "$root/etc/sudoers.d/runner"
pmset -a sleep 0 displaysleep 0 disksleep 0
ssh-keygen -A
launchctl enable system/com.openssh.sshd
launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist
post "$root/var/log/setup-first.log" first
post "$root"/etc/ssh/ssh_host_ed25519_key.pub hostkey
rm -f "$root"/Library/LaunchDaemons/local.setup.first.plist
