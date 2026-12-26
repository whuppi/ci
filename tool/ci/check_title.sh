#!/usr/bin/env bash
# Checks that a pull request's title is a Conventional Commits subject.
#
# The title becomes the squash commit's subject, and the release notes and the
# version are read from those subjects, so a title of another form is refused
# before the merge. The form is `<type>[(<scope>)][!]: <subject>`, with the
# type one of the lines of the types file. A package that carries its own
# tool/commit-types.txt wins; the file of the repository that holds this
# script is the shared fallback, which is what the reusable pull-request.yml
# wants: the repository list first, whuppi/ci's list behind it.
#
# Env: TITLE, the title to check.
#
# Override for the offline test (check_title_test.sh); its default is what a
# runner uses:
#   CHECK_TITLE_TYPES   the types file (default tool/commit-types.txt of the
#                       current checkout, else of this repository)
#
# Usage: TITLE='feat: a thing' check_title.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/capability_lib.sh"
types_file="${CHECK_TITLE_TYPES:-}"
if [ -z "$types_file" ]; then
  types_file=tool/commit-types.txt
  [ -f "$types_file" ] || types_file="$(ci_root)/tool/commit-types.txt"
fi
title="${TITLE:-}"

[ -f "$types_file" ] || { echo "::error::check-title: no types file at $types_file" >&2; exit 1; }
types="$(paste -sd'|' "$types_file")"
if ! grep -E "^(${types})(\(.+\))?!?: .+" <<< "$title" > /dev/null; then
  echo "::error::check-title: the title is not '<type>[(<scope>)][!]: <subject>' with a type of $(paste -sd' ' "$types_file"): '$title'" >&2
  exit 1
fi
echo "the title is valid: $title"
