#!/usr/bin/env bash
# Checks that the packages the linux-packages capability installs for its own row are there.
#
# The check of the linux-packages capability: `make check-linux-packages` runs
# it, on a Linux runner after the capability installed ninja-build and
# libgtk-3-dev (the packages of the check's row), or on an Ubuntu machine that
# has both. It asks dpkg for each package, then asks the machine for what each
# gives: the `ninja` program and GTK 3 in pkg-config. It fails on any other
# system, since the capability installs nothing there.
#
# Overrides for the offline test (check_linux_packages_test.sh); each default is
# what a runner uses, so nothing changes when they are unset:
#   LINUX_PACKAGES_SYSTEM   the system name `uname -s` prints (default: ask uname)
#
# Usage: check_linux_packages.sh
set -euo pipefail

die() {
  echo "::error::linux-packages: $*" >&2
  exit 1
}

system="${LINUX_PACKAGES_SYSTEM:-$(uname -s)}"
[ "$system" = Linux ] || die "the packages are Ubuntu packages and this system is $system"

for package in ninja-build libgtk-3-dev; do
  dpkg -s "$package" > /dev/null 2>&1 || die "$package is not installed"
  echo "installed: $package"
done
command -v ninja > /dev/null || die "ninja-build is installed but the ninja program is not on the path"
pkg-config --exists gtk+-3.0 || die "libgtk-3-dev is installed but pkg-config does not know gtk+-3.0"
echo "ninja and gtk+-3.0 found"
