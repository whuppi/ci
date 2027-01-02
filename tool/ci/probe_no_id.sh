#!/usr/bin/env bash
# Probe only: the gate must refuse the draw of the job no-id, which said nothing.
# Env: NEEDS, the needs context of the job.
set -uo pipefail

out="$(JOBS='["no-id"]' TABLE=tool/probe.noid.json bash actions/gate/judge.sh 2>&1)"
code=$?
echo "$out"
if [ "$code" = 1 ] && grep -F "does not say whether it ran the row" <<<"$out" > /dev/null; then
  echo "proved: a draw that says nothing is refused"
  exit 0
fi
echo "refuted: the gate answered $code"
exit 1
