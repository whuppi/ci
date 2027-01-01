#!/usr/bin/env bash
# Runs in the installed system over ssh: installs Apple's Command Line Tools with no
# window, through softwareupdate.
#
# The flag file makes softwareupdate offer the tools; without it they are not listed.
# A system that has them already is left as it is.
set -euo pipefail

if xcode-select -p > /dev/null 2>&1; then
  clang --version
  exit 0  # passes: the tools are there, and clang just ran
fi

flag=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
sudo touch "$flag"
label="$(softwareupdate -l 2>/dev/null | sed -n 's/^\* Label: \(Command Line Tools.*\)/\1/p' | tail -n 1)"
[ -n "$label" ] || { echo "softwareupdate offers no Command Line Tools" >&2; exit 1; }
echo "installing $label"
sudo softwareupdate -i "$label" --verbose < /dev/null 2>&1 | tail -n 5
sudo rm -f "$flag"
xcode-select -p
clang --version
