#!/usr/bin/env bash
# Switches off, in the freshly started arm64 system, work that macOS does for a person at a
# desk and that costs a translated processor minutes: Spotlight's index, the search for
# software updates, and Time Machine; and the daemon of Tart, which Cirrus' images carry.
# Each goes off by the command Apple gives for it.
#
# It also halts audiomxd while nobody is logged in at the screen. macOS 27 has a fault
# there: audiomxd asks configd who sits at the screen, takes "nobody" for a service that
# died, and asks again at once, without end, which takes more than one processor for the
# two (github.com/je4yfc/macos-audiomxd-governor-bugfix, issue 1; github.com/Cosmo/pectin,
# issue 21). A halted audiomxd ends both. With a person at the screen it is left alone.
# This machine has no sound device, so no test here can play anything through it.
#
# Nothing else that a package calls is touched: files, network, keychain, windows and the
# system's own checks of a program stay as they are.
#
# It runs as the user runner. What could not be switched off is named, and the exit code
# says so; the row goes on, only slower.
#
# Usage: guest_quiet.sh
set -uo pipefail

failed=0
off() { # off <what> <command…>
  local what="$1"
  shift
  if sudo -n "$@" > /dev/null 2>&1; then
    echo "macos-vm: switched off: $what"
  else
    echo "macos-vm: could not switch off: $what" >&2
    failed=1
  fi
}
off "Spotlight's index" mdutil -a -i off
off "the search for software updates" softwareupdate --schedule off
off "Time Machine" tmutil disable
# Nothing of ours talks to Tart's daemon. It is off from the next boot; the port that
# boot_arm64.sh gives the machine serves the boot before.
off "Tart's guest daemon" launchctl disable system/org.cirruslabs.tart-guest-daemon
case "$(stat -f %Su /dev/console 2> /dev/null)" in
  # The screen's owner when no person is logged in: the system, or the login window's side.
  root | _windowserver | loginwindow | '')
    sound="$(pgrep -x audiomxd)"
    if [ -n "$sound" ]; then off "audiomxd, which spins while nobody is logged in" kill -STOP "$sound"; fi ;;
esac
exit "$failed"  # passes: 1 when something could not be switched off
