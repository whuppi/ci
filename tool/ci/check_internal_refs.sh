#!/usr/bin/env bash
# Checks that every internal reference to this repository on main says @main.
#
# The stamping guard: the release stamps @main to the release tag in a detached
# commit, so a version tag that leaks back into main would freeze an internal
# reference at an old release. It fails when a `uses:` key of a workflow or an
# action names this repository at anything but @main (a commented example, which
# shows a repository the pin, is not a `uses:` key), and when a checkout of this
# repository in a workflow names a ref that is not main. `make check-internal-refs`
# runs it.
#
# Usage: check_internal_refs.sh [root]    (default: the repository's root)
set -euo pipefail

if [ "$#" -gt 1 ]; then
  echo "usage: $0 [root]" >&2
  exit 2
fi
root="${1:-$(cd "$(dirname "$0")/../.." && pwd)}"
[ -d "$root" ] && [ -r "$root" ] || { echo "check_internal_refs: no such folder: $root" >&2; exit 2; }
cd "$root" || { echo "check_internal_refs: cannot enter $root" >&2; exit 2; }

bad="$(grep -rnE 'uses:[[:space:]]*whuppi/ci[^@[:space:]]*@' .github/workflows/ actions/ \
  | grep -v '@main' \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
if [ -n "$bad" ]; then
  printf '%s\n' "$bad"
  echo "::error::internal whuppi/ci refs on main must be @main (the release stamps tags)" >&2
  exit 1
fi

ref_bad="$(grep -rn -A3 'repository: whuppi/ci' .github/workflows/ \
  | grep -E '[[:space:]]ref:' | grep -v 'ref: main' || true)"
if [ -n "$ref_bad" ]; then
  printf '%s\n' "$ref_bad"
  echo "::error::checkout of whuppi/ci on main must use ref: main" >&2
  exit 1
fi
echo "✓ all internal whuppi/ci refs are @main"
