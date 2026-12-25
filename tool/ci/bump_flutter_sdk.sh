#!/usr/bin/env bash
# Raises the Flutter SDK pin of every .fvmrc in the repository to latest stable.
#
# The version comes from Google's own release index: the hash of the current
# stable release names the one entry whose version is taken. A value that is
# not an exact three-part number is refused, because it is interpolated into
# the rewrite below. Files under vendor/ are never touched. With no index, no
# version or no pin to read, the run fails and names what is missing; with
# nothing to change it says the pin is current and ends well.
#
# Env: RELEASES_FILE  read the index from this file (default unset)
#      RELEASES_URL  otherwise fetch it from here (default the Google index)
# Runs in the repository whose .fvmrc files are bumped (current directory).
#
# Usage: bump_flutter_sdk.sh
set -euo pipefail

url="${RELEASES_URL:-https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json}"
if [ -n "${RELEASES_FILE:-}" ]; then
  releases="$(cat "$RELEASES_FILE")"
else
  releases="$(curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 30 "$url" 2> /dev/null || true)"
fi
cur="$(jq -r '.flutter // empty' .fvmrc)"
stable_hash="$(jq -r '.current_release.stable // empty' <<< "$releases" 2> /dev/null || true)"
latest="$(jq -r --arg h "$stable_hash" '.releases[] | select(.hash == $h) | .version // empty' <<< "$releases" 2> /dev/null | sed -n 1p || true)"
# latest is interpolated into the sed below. Keep the exact-semver gate
# or a crafted upstream value becomes sed injection.
if [ -n "$latest" ] && ! printf '%s' "$latest" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' > /dev/null; then
  echo "::error::implausible flutter version from upstream: '$latest'" >&2
  exit 1
fi
[ -n "$latest" ] || { echo "::error::cannot bump the Flutter SDK: no stable version could be read from the release index $url" >&2; exit 1; }
[ -n "$cur" ] || { echo "::error::cannot bump the Flutter SDK: .fvmrc has no flutter pin" >&2; exit 1; }
if [ "$cur" = "$latest" ]; then
  echo "Flutter SDK already current ($cur)."
  exit 0  # passes: the pin already holds the latest stable release
fi
echo "flutter: $cur -> $latest"
while IFS= read -r f; do
  [ -f "$f" ] || continue  # passes: a deleted file git still lists
  sed -i.bak "s/\"flutter\": *\"[^\"]*\"/\"flutter\": \"$latest\"/" "$f" && rm -f "$f.bak"
done < <(git ls-files -co --exclude-standard ':(glob)**/.fvmrc' | grep -v '^vendor/')
