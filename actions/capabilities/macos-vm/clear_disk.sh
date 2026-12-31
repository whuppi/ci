#!/usr/bin/env bash
# Frees a hosted Linux runner's disk for a macOS image: removes the toolchains and
# container images the runner comes with, which the virtual machine never uses.
#
# It runs on a GitHub-hosted Linux runner only, where the machine is thrown away after
# the job; anywhere else it refuses, since it would remove a person's tools.
#
# With --keep-tools, or INPUTS_ARCH=arm64 in the environment, the runner's tool cache stays, except CodeQL: the build of the arm64
# emulator needs its Go.
#
# Usage: clear_disk.sh [--keep-tools]
set -euo pipefail

if [ "${RUNNER_ENVIRONMENT:-}" != github-hosted ] || [ "${RUNNER_OS:-}" != Linux ]; then
  echo "::error::macos-vm: clear_disk.sh removes toolchains, so it runs on a GitHub-hosted Linux runner only" >&2
  exit 1
fi

tools=/opt/hostedtoolcache
if [ "${1:-}" = --keep-tools ] || [ "${INPUTS_ARCH:-x64}" = arm64 ]; then tools=/opt/hostedtoolcache/CodeQL; fi
df -h /
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /usr/local/.ghcup "$tools" \
  /usr/share/swift /usr/local/share/powershell /usr/local/share/chromium /usr/lib/google-cloud-sdk /opt/az
sudo docker image prune -af > /dev/null || echo "::warning::macos-vm: the container images could not be removed"
df -h /
