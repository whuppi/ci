#!/usr/bin/env bash
# Runs in the guest while an image is built: reads one Xcode archive from its input,
# puts the app at /Applications/Xcode_<version>.app and makes it ready to use.
#
# A xip is expanded by Apple's own xip, which checks its signature. A tar is unpacked as
# it is. Either must hold exactly one app at its top, built for this machine's processor.
#
# Usage: guest_xcode.sh <version> <xip|tar> < <archive>
set -euo pipefail

version="${1:?usage: guest_xcode.sh <version> <xip|tar>}"
kind="${2:?usage: guest_xcode.sh <version> <xip|tar>}"
work="$HOME/xcode-unpack"
app="/Applications/Xcode_$version.app"

rm -rf "${work:?}"
mkdir -p "$work"
cd "$work"
case "$kind" in
  xip)
    cat > Xcode.xip
    xip --expand Xcode.xip
    rm -f Xcode.xip ;;
  tar) tar -xf - ;;
  *) echo "guest_xcode.sh: the archive is a xip or a tar, got '$kind'" >&2; exit 2 ;;
esac
found="$(find . -maxdepth 1 -name '*.app')"
[ "$(grep -c . <<< "$found")" -eq 1 ] || { echo "the archive holds not exactly one app at its top: $found" >&2; exit 1; }
archs="$(lipo -archs "$found/Contents/MacOS/Xcode")"
case " $archs " in
  *" $(uname -m) "*) ;;
  *) echo "Xcode $version is built for $archs, and this machine is $(uname -m), so it cannot run here" >&2; exit 1 ;;
esac
sudo rm -rf "${app:?}"
sudo mv "$found" "$app"
sudo chown -R root:wheel "$app"
cd /
rm -rf "${work:?}"

sudo xcode-select -s "$app/Contents/Developer"
sudo xcodebuild -license accept < /dev/null
sudo xcodebuild -runFirstLaunch < /dev/null
xcodebuild -version
xcodebuild -showsdks
