#!/usr/bin/env bash
# Prints unread=true or unread=false, as a GITHUB_OUTPUT line, for the classes
# answer in CLASSES. Every event takes base and portability, so [] is only
# the answer of an unread pull request. Needs no other input.
set -euo pipefail

if [ "${CLASSES:-}" = '[]' ]; then
  echo "unread=true"
else
  echo "unread=false"
fi
