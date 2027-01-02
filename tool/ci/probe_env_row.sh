#!/usr/bin/env bash
# Probe only: says of each claim about env.ROW whether the run proves or refutes it.
# Usage: probe_env_row.sh <claim> <wanted> <got>
set -euo pipefail

if [ "$2" = "$3" ]; then
  echo "proved: $1 ($3)"
else
  echo "refuted: $1 (wanted '$2', got '$3')"
fi
