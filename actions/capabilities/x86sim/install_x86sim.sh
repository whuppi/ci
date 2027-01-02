#!/usr/bin/env bash
# Installs the pinned x86Sim release on a Linux runner and readies the host for it.
#
# In order: the disk is freed (a runtime unpacks to about 30 GB); the release's AppImage
# is fetched by its digest in tool/versions.env and unpacked once, so no FUSE is needed; our
# translator goes over the release's own (install_translator.sh), which has to happen before
# the first x86sim command, since that command copies the release for the phones to run;
# the command `x86sim` is written into the state folder; Ubuntu's AppArmor rule against
# unprivileged user namespaces is switched off, which Darling needs to run without root;
# and x86Sim's own refusal of a boot on a busy machine is switched off, since its
# translation, just before the boot, leaves the load over its limit.
#
# The state folder is RUNNER_TEMP/x86sim: bin/ (the command), appimage/, data/ and cache/
# (the runtime, the devices, the translated code).
#
# Overrides for the offline test (install_x86sim_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   X86SIM_TMP       the folder of the state folder (default RUNNER_TEMP)
#   X86SIM_FETCH     the download script (default tool/fetch_verified.sh)
#   X86SIM_CLEAR     the script that frees the disk (default macos-vm/clear_disk.sh)
#   X86SIM_AS_ROOT   the command that runs sysctl as root; set and empty runs it as the
#                    caller (default sudo)
#
# Usage: install_x86sim.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/x86sim_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
source "$CI_ROOT/tool/versions.env"
export BOUNDED_SUBJECT=x86sim

die() {
  echo "::error::x86sim: $*" >&2
  exit 1
}

fetch="${X86SIM_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
clear="${X86SIM_CLEAR:-$here/../macos-vm/clear_disk.sh}"
as_root="$(as_root X86SIM)"
state="${X86SIM_TMP:-${RUNNER_TEMP:?}}/x86sim"
mkdir -p "$state/bin" "$state/data" "$state/cache"

[ -n "${X86SIM_VERSION:-}" ] || die "tool/versions.env pins no X86SIM_VERSION"

echo "x86sim: freeing the disk"
bash "$clear" --keep-tools

echo "x86sim: fetching x86Sim $X86SIM_VERSION"
bash "$fetch" "https://github.com/x86sim/x86sim/releases/download/v$X86SIM_VERSION/x86sim-$X86SIM_VERSION-x86_64.AppImage" \
  "${X86SIM_SHA256_LINUX_X64:-}" "$state/x86sim.AppImage" || die "the release could not be fetched by its digest"
chmod +x "$state/x86sim.AppImage"

unpack() {
  cd "$state" && ./x86sim.AppImage --appimage-extract > /dev/null
}
rm -rf "${state:?}/appimage" "${state:?}/squashfs-root"
bounded "$X86SIM_INSTALL_LIMIT" unpack || die "the release did not unpack"
mv "$state/squashfs-root" "$state/appimage"
rm -f "${state:?}/x86sim.AppImage"

# Before the first x86sim command, which copies the release for the phones to run.
X86SIM_TMP="${state%/x86sim}" bash "$here/install_translator.sh"

cat > "$state/bin/x86sim" <<EOF
#!/bin/sh
exec "$state/appimage/AppRun" x86sim "\$@"
EOF
chmod +x "$state/bin/x86sim"

$as_root sysctl -q -w kernel.apparmor_restrict_unprivileged_userns=0 ||
  die "unprivileged user namespaces could not be allowed, which Darling needs"

export X86SIM_DATA="$state/data" X86SIM_CACHE="$state/cache"
bounded "$X86SIM_COMMAND_LIMIT" "$state/bin/x86sim" limits set X86SIM_MAX_LOAD=0 ||
  die "x86Sim's load limit could not be switched off"
echo "x86sim: installed in $state"
