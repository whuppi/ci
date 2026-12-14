#!/usr/bin/env bash
# Prints inert=true or inert=false, as a GITHUB_OUTPUT line, for the classes
# answer in CLASSES. Every event takes base and portability, so [] is only
# the answer of an inert pull request. Needs no other input.
set -euo pipefail

if [ "${CLASSES:-}" = '[]' ]; then
  echo "inert=true"
else
  echo "inert=false"
fi
