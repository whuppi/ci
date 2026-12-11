#!/usr/bin/env bash
# Fails a step, with a message of the caller's, when a variable it needs is empty.
#
# A secret that is not set reaches a step as an empty variable, and the command
# that needs it then fails far from the cause. A workflow calls this first.
#
# Usage: require_env.sh <variable name> <what to say when it is empty>
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 <variable name> <message>" >&2; exit 2; }
name="$1"
if [ -z "${!name:-}" ]; then
  echo "::error::$2" >&2
  exit 1
fi
