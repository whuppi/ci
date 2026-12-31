#!/usr/bin/env bash
# ────────────────────────────────────────────────────────────────────
# fetch_verified.sh — the ONLY door for downloading a third-party binary.
#
# Fail-closed: refuses unless the bytes match the pinned sha256. No
# "verify if a hash exists" path — a missing/placeholder hash is itself a
# refusal. TLS protects the wire; this protects against a repointed tag,
# a compromised release, or a CDN swap.
#
# Pinned hashes live in tool/versions.env (single source). Callers source
# that, then pass the right per-platform value in.
#
# Env:    FETCH_PAUSE  seconds before a broken transfer is made again (default 2)
#
# Usage:  fetch_verified.sh <url> <sha256> <dest>
#         (<sha256> may carry an optional "sha256:" prefix)
# Exit:   0 = downloaded + verified   1 = download or hash failure
#         2 = no pinned hash supplied (fail-closed)
# ────────────────────────────────────────────────────────────────────
set -uo pipefail

URL="${1:?usage: fetch_verified.sh <url> <sha256> <dest>}"
DEST="${3:?usage: fetch_verified.sh <url> <sha256> <dest>}"
# An empty/unset hash must hit the fail-closed refusal below (exit 2),
# not a usage error — a missing pin is the exact case to refuse loudly.
WANT="${2-}"
WANT="${WANT#sha256:}"
# Accept only exactly 64 lowercase hex; one rule fails closed on every other
# shape (empty, TODO, truncated, uppercase, whitespace).
WANT="$(printf '%s' "$WANT" | tr 'A-Z' 'a-z' | tr -d '[:space:]')"
if ! printf '%s' "$WANT" | grep -E '^[0-9a-f]{64}$' >/dev/null; then
  echo "refusing to download $URL — pin is not a 64-char sha256 (fail-closed)." >&2
  exit 2
fi

# again <command> [args…]: runs a curl, and once more, three times at most, when the
# transfer itself broke off: a part of the file (18), TLS that failed (35), nothing
# received (52), a failed send (55) or receive (56), or an HTTP/2 stream that ended (92).
# curl's own --retry takes none of them (it takes 5xx, 408, 429 and timeouts), and
# --retry-all-errors is unknown to curl 7.68 and would ask again for a 404.
again() {
  local status=0 tries=0
  while :; do
    "$@" && return 0  # passes: the transfer ended well
    status=$?
    case "$status" in 18 | 35 | 52 | 55 | 56 | 92) ;; *) break ;; esac
    [ "$tries" -lt 3 ] || break
    tries=$((tries + 1))
    echo "the transfer broke off (exit $status); making it again, $tries of 3" >&2
    sleep "${FETCH_PAUSE:-2}"
  done
  return "$status"  # passes: never, a transfer that ended well has returned above
}

# Bound on stall (under 2KB/s for 30s), not total time, so a large asset on a
# slow link still finishes; --max-time is the backstop for a hung pipe.
fetch() {
  again curl -sSL --fail --retry 3 --retry-delay 2 --max-redirs 5 --connect-timeout 10 \
       --speed-limit 2048 --speed-time 30 --max-time 1800 "$@" -o "$DEST"
}

# A GitHub release asset has a second door: the REST API serves the same
# bytes from another path. The release-download URL has answered 504 for
# hours while the API served the asset, so a failed download of one tries
# the API before giving up. The hash check below is the same either way.
from_api() {
  local rest owner repo tag name api id auth=()
  rest="${URL#https://github.com/}"
  [ "$rest" != "$URL" ] || return 1
  IFS=/ read -r owner repo r1 r2 tag name <<<"$rest"
  [ "$r1/$r2" = releases/download ] && [ -n "$name" ] || return 1
  [ -n "${GH_TOKEN:-${GITHUB_TOKEN:-}}" ] && auth=(-H "Authorization: Bearer ${GH_TOKEN:-${GITHUB_TOKEN:-}}")
  api="https://api.github.com/repos/$owner/$repo/releases/tags/$tag"
  id=$(curl -sSL --fail --retry 3 --connect-timeout 10 --max-time 60 ${auth[@]+"${auth[@]}"} "$api" \
       | jq -r --arg n "$name" '.assets[] | select(.name == $n) | .id') || return 1
  [ -n "$id" ] || return 1
  echo "release download failed; fetching $name through the GitHub API" >&2
  fetch ${auth[@]+"${auth[@]}"} -H "Accept: application/octet-stream" \
    "https://api.github.com/repos/$owner/$repo/releases/assets/$id"
}

fetch "$URL" || from_api \
  || { echo "download failed or stalled: $URL" >&2; exit 1; }

# Feed the file on stdin, never as a path argument: GNU coreutils (and Perl
# shasum) escape the output line — a backslash before the digest — when the
# filename contains a backslash, which every Windows Git Bash path does. Stdin
# keeps the filename out of the output, so the digest is clean on every OS.
if command -v sha256sum >/dev/null 2>&1; then
  GOT=$(sha256sum < "$DEST" | awk '{print $1}')
else
  GOT=$(shasum -a 256 < "$DEST" | awk '{print $1}')
fi

if [ "$GOT" != "$WANT" ]; then
  echo "HASH MISMATCH — refusing $URL" >&2
  echo "  expected $WANT" >&2
  echo "  got      $GOT" >&2
  rm -f "$DEST"
  exit 1
fi
echo "✓ verified $(basename "$DEST") ($GOT)"
