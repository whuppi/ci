#!/usr/bin/env bash
# connect.sh <owner/repo> <run-id> <host-key-line|-> [command…] — log in to a runner that
# actions/debug-ssh opened. The host-key line is the one the job's log prints, as
# <words>.trycloudflare.com ssh-ed25519 <key>; give it as the third argument, or give - to
# paste it on standard input. It is the trust anchor: the job's log reaches you over GitHub's
# HTTPS, and the connection verifies the runner against that line alone, never against the
# network, the tunnel or the run's artifacts. An artifact supplies only the login, and only the
# one that names the line's host is used: each job of a run that opened a tunnel has its own.
#
# Waits for that ssh-info-<words> artifact (it exists while the job is still running) and for
# the tunnel's name to resolve, then runs ssh through `cloudflared access tcp`. Exits non-zero,
# saying why, when the run ends without a tunnel, when it has tunnels and none at the line's
# host, or when the name does not resolve.
#
# The key is whichever key in your agent or ~/.ssh GitHub knows; set
# DEBUG_SSH_KEY=<path> to pick one when you hold several.
#
# cloudflared is DEBUG_SSH_CLOUDFLARED=<path>, else the one on PATH, else the release pinned in
# tool/versions.env, downloaded once through tool/fetch_verified.sh into
# ${XDG_CACHE_HOME:-~/.cache}/whuppi-ci. Runs on macOS and Linux, not on Windows.
#
# Overrides for the offline test (connect_test.sh):
#   DEBUG_SSH_FETCH          the download script (default tool/fetch_verified.sh)
#   DEBUG_SSH_ARTIFACT_LIMIT seconds to wait for the line's own artifact once the run has
#                            another job's (block below, default 60)
#   DEBUG_SSH_RESOLVE_LIMIT  seconds to wait for the name to resolve (block below, default 120)
: "${DEBUG_SSH_ARTIFACT_LIMIT:=60}"  # seconds to wait for the line's artifact beside another job's
: "${DEBUG_SSH_ARTIFACT_PAUSE:=15}"  # seconds between two looks at the run's artifacts
: "${DEBUG_SSH_RESOLVE_LIMIT:=120}"  # seconds to wait for the tunnel's name to resolve
: "${DEBUG_SSH_RESOLVE_PAUSE:=2}"    # seconds between two looks at the name
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
source "$root/tool/ci/wait_lib.sh"

usage="usage: connect.sh <owner/repo> <run-id> <host-key-line|-> [command…]   (macOS and Linux only)"
repo="${1:?$usage}"
run="${2:?$usage}"
line="${3:?$usage}"
shift 3
if [ "$line" = - ]; then IFS= read -r line || true; fi
if [[ ! "$line" =~ ^([a-z0-9-]+\.trycloudflare\.com)\ ssh-ed25519\ [A-Za-z0-9+/=]+$ ]]; then
  echo "the host key line must be the job's line: <words>.trycloudflare.com ssh-ed25519 <key>, as the job prints it" >&2
  exit 2
fi
host="${BASH_REMATCH[1]}"

dir="$(mktemp -d)"; trap 'rm -rf "${dir:?}"' EXIT

# download_cloudflared <file>: puts the pinned release for this machine there.
download_cloudflared() {
  local program="$1" asset sha
  case "$(uname -s) $(uname -m)" in
    "Darwin arm64") asset=cloudflared-darwin-arm64.tgz sha="$CLOUDFLARED_SHA256_MACOS_ARM64" ;;
    "Darwin x86_64") asset=cloudflared-darwin-amd64.tgz sha="$CLOUDFLARED_SHA256_MACOS_X64" ;;
    "Linux x86_64") asset=cloudflared-linux-amd64 sha="$CLOUDFLARED_SHA256_LINUX_X64" ;;
    "Linux aarch64"|"Linux arm64") asset=cloudflared-linux-arm64 sha="$CLOUDFLARED_SHA256_LINUX_ARM64" ;;
    *) echo "no pinned cloudflared for $(uname -s) $(uname -m); install one and set DEBUG_SSH_CLOUDFLARED" >&2; exit 1 ;;
  esac
  echo "downloading cloudflared $CLOUDFLARED_VERSION to $program" >&2
  bash "${DEBUG_SSH_FETCH:-$root/tool/fetch_verified.sh}" \
    "https://github.com/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION/$asset" "$sha" "$dir/$asset" >&2
  case "$asset" in
    *.tgz) tar xz -C "$dir" -f "$dir/$asset" ;;
    *) mv "$dir/$asset" "$dir/cloudflared" ;;
  esac
  chmod +x "$dir/cloudflared"
  # Into place by a rename, so an interrupted copy is never taken for the program.
  mkdir -p "$(dirname "$program")"
  cp "$dir/cloudflared" "$program.$$"
  mv "$program.$$" "$program"
}

if [ -n "${DEBUG_SSH_CLOUDFLARED:-}" ]; then
  cloudflared="$DEBUG_SSH_CLOUDFLARED"
  [ -x "$cloudflared" ] || { echo "DEBUG_SSH_CLOUDFLARED is not a program: $cloudflared" >&2; exit 1; }
elif ! cloudflared="$(command -v cloudflared)"; then
  source "$root/tool/versions.env"
  cloudflared="${XDG_CACHE_HOME:-$HOME/.cache}/whuppi-ci/cloudflared-$CLOUDFLARED_VERSION/cloudflared"
  [ -x "$cloudflared" ] || download_cloudflared "$cloudflared"
fi

# Reads the artifacts in $dir/info: sets target to what connect.txt holds beside the host.txt
# that names the line's host, or to nothing, and others to the hosts of all of them.
target="" others=""
read_artifacts() {
  local file at
  target="" others=""
  while IFS= read -r file; do
    at="$(cat "$file")"
    [[ "$at" =~ ^[a-z0-9-]+\.trycloudflare\.com$ ]] || at="an address of another form"
    others="${others:+$others, }$at"
    if [ "$at" = "$host" ]; then target="$(cat "$(dirname "$file")/connect.txt")"; fi
  done < <(find "$dir/info" -name host.txt | sort)
}

# Another job's artifact may come some seconds before the line's own, so the run is looked
# at again until DEBUG_SSH_ARTIFACT_LIMIT has passed since the first one, or until it ends.
deadline=""
for _ in $(seq 1 120); do
  rm -rf "${dir:?}/info"
  if gh run download "$run" -R "$repo" -p 'ssh-info-*' -D "$dir/info" >/dev/null 2>&1; then
    read_artifacts
    if [ -n "$target" ]; then break; fi
    [ -n "$deadline" ] || deadline="$(clock_at "$DEBUG_SSH_ARTIFACT_LIMIT")"
  fi
  ended=false
  if [ "$(gh run view "$run" -R "$repo" --json status -q .status)" = completed ]; then ended=true; fi
  if [ -n "$others" ] && { [ "$ended" = true ] || clock_past "$(clock_at)" "$deadline"; }; then
    echo "the run has tunnels at $others; the line is for $host" >&2
    exit 1
  fi
  if [ "$ended" = true ]; then
    echo "run $run ended without opening a tunnel; read its log: gh run view $run -R $repo --log-failed" >&2
    exit 1
  fi
  sleep "$DEBUG_SSH_ARTIFACT_PAUSE"
done
[ -n "$target" ] || { echo "no tunnel after 30 minutes of waiting on run $run" >&2; exit 1; }
if [[ ! "$target" =~ ^([a-z]+)@([a-z0-9-]+\.trycloudflare\.com)$ ]] || [ "${BASH_REMATCH[2]}" != "$host" ]; then
  echo "the run's ssh-info artifact does not hold <login>@$host" >&2
  exit 1
fi
user="${BASH_REMATCH[1]}"

# curl's status 6 is a name that does not resolve and 28 a time limit that ran out. Any
# other answer means that the name is known; ssh then says what else is wrong. The path is
# answered by Cloudflare itself, so the look does not reach the runner's sshd.
name_resolves() {
  local rc=0
  curl -s --max-time 10 -o /dev/null "https://$host/cdn-cgi/trace" || rc=$?
  case "$rc" in 6|28) return 1 ;; esac
}
echo "waiting up to $DEBUG_SSH_RESOLVE_LIMIT seconds for $host to resolve" >&2
wait_until "$DEBUG_SSH_RESOLVE_LIMIT" "$DEBUG_SSH_RESOLVE_PAUSE" name_resolves 2>/dev/null || {
  echo "$host did not resolve in $DEBUG_SSH_RESOLVE_LIMIT seconds; the job may have ended, which closes the tunnel" >&2
  exit 1
}

known="$dir/known_hosts"
(umask 077 && printf '%s\n' "$line" > "$known")
chmod 600 "$known"
key=()
[ -n "${DEBUG_SSH_KEY:-}" ] && key=(-i "$DEBUG_SSH_KEY" -o IdentitiesOnly=yes)
# ssh hands the proxy command to a shell and expands % in it, so the path is quoted for both.
proxy="$(printf '%q' "$cloudflared")"
proxy="${proxy//%/%%} access tcp --hostname %h"
rc=0
ssh ${key[@]+"${key[@]}"} -o ProxyCommand="$proxy" \
  -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$known" \
  -o GlobalKnownHostsFile=/dev/null -o ServerAliveInterval=30 -o ConnectTimeout=20 \
  "$user@$host" "$@" || rc=$?
exit "$rc"
