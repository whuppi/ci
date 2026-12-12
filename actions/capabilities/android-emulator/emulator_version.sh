#!/usr/bin/env bash
# Installs the emulator, platform-tools and the API level's system image when
# they are missing, then reads the emulator's version and the image's revision:
# the two parts of the AVD cache key.
#
# The key MUST carry the real emulator version: a snapshot is QEMU state, and a
# runner-image update that ships a newer emulator makes the old snapshot fail to
# load (the emulator then cold-boots, the ~5 min the cache exists to avoid, and
# re-saves under the same key, so it never self-heals). On Linux and macOS the
# emulator is not on the stock image, so it is installed first (idempotent, a
# few seconds when present), then its version is read. Never fall back to a
# constant here: a key without the version is a key that lies.
#
# Env: ANDROID_HOME, INPUTS_API_LEVEL (the Android API level).
# Result lines, appended to the file RESULT_FILE names:
#   version=<the emulator's version, such as 36.1.9>
#   image=<the system image's revision, a number>
# Exits 1 with an error line when no sdkmanager is found or a version or revision
# cannot be read.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

SDK="$ANDROID_HOME"
if command -v cygpath &>/dev/null; then SDK="$(cygpath "$SDK")"; fi
EMU="$SDK/emulator/emulator"
# Windows ships emulator.exe; Git Bash's execvp resolves the bare
# name, but a file test must check the real name.
API="${INPUTS_API_LEVEL:?INPUTS_API_LEVEL is not set}"
# image_tag.sh answers on stdout here; its own results came from the step that
# ran it, so RESULT_FILE is taken off: this script's results are its two lines.
TAG="$(env -u RESULT_FILE bash "$(dirname "$0")/image_tag.sh" "$API" "${INPUTS_IMAGE:-}")"
IMG_PKG="system-images;android-${API};${TAG};x86_64"
IMG_PROPS="$SDK/system-images/android-${API}/${TAG}/x86_64/source.properties"
if [ ! -f "$EMU" ] && [ ! -f "$EMU.exe" ] || [ ! -f "$IMG_PROPS" ]; then
  # The launcher lives at cmdline-tools/<version>/bin/sdkmanager, and
  # at bin/sdkmanager.bat on Windows. A name glob also matches
  # lib/sdkmanager-classpath.jar, and bash then executes a zip
  # archive — match the bin/ path, never the name.
  SDKMGR="$(find "$SDK/cmdline-tools" \( -path '*/bin/sdkmanager' -o -path '*/bin/sdkmanager.bat' \) -type f | sed -n 1p)"
  [ -n "$SDKMGR" ] || { echo "::error::android-emulator: sdkmanager launcher not found under $SDK/cmdline-tools" >&2; exit 1; }
  yes | "$SDKMGR" --licenses > /dev/null 2>&1 || true
  "$SDKMGR" "emulator" "platform-tools" "$IMG_PKG" > /dev/null
fi
# The SDK's own package manifest is the source of truth and needs no
# execution: `emulator -version` on a fresh Linux install printed
# nothing parseable twice in a row (it wants a display / KVM to get
# that far). Fall back to running it only when the file is missing.
VER=$(grep -oE '^Pkg\.Revision=[0-9]+\.[0-9]+\.[0-9]+' "$SDK/emulator/source.properties" 2>/dev/null | sed -n 1p | cut -d= -f2 || true)
if [ -z "$VER" ]; then
  VER=$("$EMU" -version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sed -n 1p || true)
fi
if [ -z "$VER" ]; then
  echo "--- emulator -version output ---"; "$EMU" -version 2>&1 | sed -n '1,20p' || true
fi
if [ -z "$VER" ]; then
  echo "::error::android-emulator: Android emulator version could not be read from $EMU — the AVD cache key would be unversioned" >&2
  exit 1
fi
# The snapshot is guest RAM taken on ONE system-image build. Google
# re-publishes `system-images;android-N;aosp_atd;x86_64` under the
# same package name with a new revision, and a snapshot resumed onto
# a different build comes up with dead system services ("No service
# published for: input" on the action's first adb command — 3 of 4
# Linux rows, measured 2026-08-30). The image revision is part of
# what the snapshot IS, so it is part of the key; the SDK archive
# pins the same revision on every run, so the pair stays matched.
IMG=$(grep -oE '^Pkg\.Revision=[0-9]+' "$IMG_PROPS" 2>/dev/null | sed -n 1p | cut -d= -f2 || true)
if [ -z "$IMG" ]; then
  echo "::error::android-emulator: system image revision could not be read from $IMG_PROPS — the AVD cache key would be unversioned" >&2
  exit 1
fi
write_result version "$VER"
write_result image "$IMG"
echo "Emulator version: $VER; system image android-${API} ${TAG} revision $IMG"
