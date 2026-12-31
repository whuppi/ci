#!/usr/bin/env bash
# Switches off, in the freshly started arm64 system, work that macOS does for a person at a
# desk and that costs an emulated processor minutes: Spotlight's index, the search for
# software updates, and Time Machine.
#
# Each goes off by the command Apple gives for it, and none of them is a part a package
# calls: files, network, keychain, sound, windows and the system's own checks of a program
# stay as they are. A service that a package might use never belongs in this list, however
# much time it takes.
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
exit "$failed"  # passes: 1 when something could not be switched off
