#!/usr/bin/env bash
# check_make_args.sh <text> <output file>
# Turns the make-args input into words for `make`: split on spaces and
# newlines, every word NAME=value with a narrow value alphabet, one word per
# line in the output file. A word outside that shape refuses the whole input
# (exit 2) and no file is written, so an argument can never become shell code.
set -euo pipefail
export LC_ALL=C

[ "$#" -eq 2 ] || { echo "usage: check_make_args.sh <text> <output file>" >&2; exit 2; }
text="$1"
out="$2"

pattern='^[A-Za-z_][A-Za-z0-9_]*=[A-Za-z0-9._/:+,@%-]*$'
words=()
set -f
IFS=$' \n'
for word in $text; do
  if ! [[ "$word" =~ $pattern ]]; then
    echo "make-args: refused \"$word\": only NAME=value with letters, digits and ._/:+,@%-" >&2
    exit 2
  fi
  words+=("$word")
done
unset IFS
set +f

: > "$out"
if [ "${#words[@]}" -gt 0 ]; then
  printf '%s\n' "${words[@]}" > "$out"
fi
