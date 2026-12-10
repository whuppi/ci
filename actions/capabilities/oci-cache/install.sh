#!/usr/bin/env bash
# Installs the pinned, hash-verified oras on any runner.
#
# The oci-cache capability's install step: action.yml only runs this script,
# copies its result lines to GITHUB_OUTPUT and writes the fixed PATH literals
# per system. Linux ships an oras on the runner image, but an unpinned tool is
# a tool that changes under CI, so the pinned one is installed on every OS. It
# reads the pins from tool/versions.env and downloads through
# tool/fetch_verified.sh, both found from this file's own location. A marker
# file says the pinned one is already there: then nothing is downloaded.
#
# Result: when INSTALL_RESULT names a file, it gets one line at the end,
#   installed=<true when oras was installed now, false when it was already there>
# The action writes the PATH literal only for installed=true, as before. The
# script never writes GITHUB_PATH.
#
# Overrides for the offline test (install_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   ORAS_FETCH      the download script (default tool/fetch_verified.sh)
#   ORAS_UNPACK     the zip unpacker (default tool/ci/unpack_zip.sh)
#   ORAS_AS_ROOT    the command that runs a write as root on Linux and macOS;
#                   set and empty runs it as the caller (default sudo)
#   ORAS_OPT_DIR    Linux and macOS install folder (default /opt/oras)
#   ORAS_WIN_DIR    Windows install folder (default /c/oras)
#   ORAS_MARKER     the file that says the pinned oras is installed (default
#                   /tmp/.oras-pinned)
# The test also puts stub `uname`, `oras` and `sudo` programs first on PATH.
#
# Usage: RUNNER_TEMP=<folder> [INSTALL_RESULT=<file>] install.sh
# The system and the architecture come from uname.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
CI_ROOT="$here/../../.."
fetch="${ORAS_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
unpack="${ORAS_UNPACK:-$CI_ROOT/tool/ci/unpack_zip.sh}"
as_root="${ORAS_AS_ROOT-sudo}"
opt_dir="${ORAS_OPT_DIR:-/opt/oras}"
win_dir="${ORAS_WIN_DIR:-/c/oras}"
marker="${ORAS_MARKER:-/tmp/.oras-pinned}"

result() { # result <true|false>
  if [ -n "${INSTALL_RESULT:-}" ]; then echo "installed=$1" > "$INSTALL_RESULT"; fi
}

if command -v oras >/dev/null 2>&1 && [ -f "$marker" ]; then result false; exit 0; fi
source "$CI_ROOT/tool/versions.env"
case "$(uname -s)" in
  Linux*)  OS=linux ;;
  Darwin*) OS=macos ;;
  MINGW*|MSYS*|CYGWIN*) OS=windows ;;
  *) echo "::error::Unsupported OS: $(uname -s)"; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64) ARCH=x64 ;;
  arm64|aarch64) ARCH=arm64 ;;
  *) echo "::error::Unsupported arch: $(uname -m)"; exit 1 ;;
esac
os_up=$(printf '%s' "$OS" | tr '[:lower:]' '[:upper:]')
arch_up=$(printf '%s' "$ARCH" | tr '[:lower:]' '[:upper:]')
HASH_VAR="ORAS_SHA256_${os_up}_${arch_up}"
EXPECTED="${!HASH_VAR:-}"
# Release asset names use Go's OS/arch words.
case "$OS" in linux) go_os=linux ;; macos) go_os=darwin ;; windows) go_os=windows ;; esac
case "$ARCH" in x64) go_arch=amd64 ;; arm64) go_arch=arm64 ;; esac
base="https://github.com/oras-project/oras/releases/download/v$ORAS_VERSION"
echo "oras $ORAS_VERSION ($OS-$ARCH, pinned, verified)"
if [ "$OS" = windows ]; then
  bash "$fetch" "$base/oras_${ORAS_VERSION}_${go_os}_${go_arch}.zip" "$EXPECTED" "$RUNNER_TEMP/oras.zip"
  bash "$unpack" "$RUNNER_TEMP/oras.zip" "$win_dir" oras.exe && rm -f "$RUNNER_TEMP/oras.zip"
  export PATH="$win_dir:$PATH"
else
  bash "$fetch" "$base/oras_${ORAS_VERSION}_${go_os}_${go_arch}.tar.gz" "$EXPECTED" "$RUNNER_TEMP/oras.tar.gz"
  $as_root mkdir -p "$opt_dir" && $as_root tar xzf "$RUNNER_TEMP/oras.tar.gz" -C "$opt_dir" oras && rm -f "$RUNNER_TEMP/oras.tar.gz"
  export PATH="$opt_dir:$PATH"
fi
oras version | sed -n 1p
touch "$marker"
result true
