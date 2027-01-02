#!/usr/bin/env bash
# Frees a hosted Linux runner's disk for a macOS image: removes the toolchains and
# container images the runner comes with, which the virtual machine never uses.
#
# It runs on a Linux runner that is thrown away after the job (require_throwaway of
# tool/ci/capability_lib.sh); anywhere else it refuses, since it would remove a
# person's tools.
#
# With --keep-tools, or INPUTS_ARCH=arm64 in the environment, the runner's tool cache
# stays, except CodeQL: the pull of the arm64 system needs its Go.
#
# With MACOS_VM_ANDROID=true or guest the host's Android SDK stays: the row's phone runs beside the
# machine.
#
# Usage: clear_disk.sh [--keep-tools]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
require_throwaway
if [ "${RUNNER_OS:-}" != Linux ]; then
  echo "::error::macos-vm: clear_disk.sh removes the toolchains of a Linux runner, so it runs on one only" >&2
  exit 1
fi

tools=/opt/hostedtoolcache
if [ "${1:-}" = --keep-tools ] || [ "${INPUTS_ARCH:-x64}" = arm64 ]; then tools=/opt/hostedtoolcache/CodeQL; fi
android=(/usr/local/lib/android)
if [ "${MACOS_VM_ANDROID:-false}" != false ]; then android=(); fi
df -h /
sudo rm -rf /usr/share/dotnet ${android[@]+"${android[@]}"} /opt/ghc /usr/local/.ghcup "$tools" \
  /usr/share/swift /usr/local/share/powershell /usr/local/share/chromium /usr/lib/google-cloud-sdk /opt/az
sudo docker image prune -af > /dev/null || echo "::warning::macos-vm: the container images could not be removed"
df -h /
