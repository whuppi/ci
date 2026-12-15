#!/usr/bin/env bash
# shellcheck shell=bash
# The secrets tool of a whuppi repository: the thin front of secrets.py, which holds
# the commands. A repository runs it from its checkout as
#   bash tool/ci_tool.sh tool/secrets/secrets.sh <command>
# docs/SECRETS.md has the commands, the declarations and the adapter contract.
set -euo pipefail

# Limits: every bound the tool holds is one of these.
# Seconds a bws or gh call may run before the adapter stops it.
BOUND_SECONDS="${CI_SECRETS_BOUND_SECONDS:-60}"
export CI_SECRETS_BOUND_SECONDS="$BOUND_SECONDS"

here="$(cd "$(dirname "$0")" && pwd)"
root="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "secrets: run the tool inside the repository's git checkout" >&2
  exit 2
}

exec python3 -I "$here/secrets.py" "$here" "$root" "$@"
