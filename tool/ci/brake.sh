#!/usr/bin/env bash
# Reads the brake of the virtual Macs: the file `brake` on the branch `brake` of one
# repository, whuppi/ci unless a caller names another (docs/BRAKE.md). It can only
# turn the machines off. The plan reads it when the model says on, and the
# macos-vm capability reads it once more before a machine boots.
#
# Prints three lines and exits 0, whatever the brake says:
#   state=on|off|unread   on: the file says `on`, or there is no brake (`none`);
#                         off: it says anything else; unread: no answer
#   commit=<sha>          the commit of the branch that was read, else empty
#   reason=<one line>     for off, the line under `off`, else what is wrong; for
#                         unread, what failed
# A run takes off and unread alike: the machines are not used. The reason is text
# someone wrote, so it is cut to one line of printable text with no `::` and no `%`.
#
# The read is GitHub's API, with BRAKE_TOKEN when it is set and with no
# credential when it is not: a pull request from a fork reads a public repository.
#
# Input by environment:
#   BRAKE_REPO    owner/name, or `none` for no brake (default whuppi/ci)
#   BRAKE_TOKEN   the token, may be empty
#   BRAKE_API     the API's address (default https://api.github.com)
: "${BRAKE_READ_LIMIT:=10}"    # seconds one call to the API may take
: "${BRAKE_TRIES:=3}"          # how often the two calls are tried
: "${BRAKE_PAUSE:=2}"          # seconds between two tries
#
# Usage: brake.sh
set -euo pipefail

repo="${BRAKE_REPO:-whuppi/ci}"
api="${BRAKE_API:-https://api.github.com}"

say() { printf 'state=%s\ncommit=%s\nreason=%s\n' "$1" "$2" "$3"; }

if [ "$repo" = none ]; then
  say on "" "this repository names no brake"
  exit 0  # passes: a caller outside the organization may have no brake
fi
if ! [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
  say unread "" "the brake's repository '$(tr -cd 'A-Za-z0-9._/-' <<< "$repo")' is not owner/name"
  exit 0  # passes: a brake that cannot be read is pulled, which the caller acts on
fi

auth=()
if [ -n "${BRAKE_TOKEN:-}" ]; then auth=(-H "Authorization: Bearer $BRAKE_TOKEN"); fi

# call <accept> <path>: one GET, its answer on standard output.
call() {
  curl -sS --fail --max-time "$BRAKE_READ_LIMIT" -H "Accept: $1" -H 'X-GitHub-Api-Version: 2022-11-28' \
    ${auth[@]+"${auth[@]}"} "$api/repos/$repo/$2"
}

commit="" body="" got=false failed=""
for ((try = 1; try <= BRAKE_TRIES; try++)); do
  if commit="$(call application/vnd.github.sha commits/brake 2>&1)" && [[ "$commit" =~ ^[0-9a-f]{40}$ ]]; then
    if body="$(call application/vnd.github.raw+json "contents/brake?ref=$commit" 2>&1)"; then
      got=true
      break
    fi
    failed="the file brake at ${commit:0:7} could not be read"
  else
    failed="the branch brake of $repo could not be read"
    commit=""
  fi
  if [ "$try" -lt "$BRAKE_TRIES" ]; then sleep "$BRAKE_PAUSE"; fi
done
if [ "$got" != true ]; then
  say unread "" "$failed after $BRAKE_TRIES tries"
  exit 0  # passes: a brake that cannot be read is pulled, which the caller acts on
fi

# one_line <text>: its first line that is not empty, printable, short, and unable
# to start a workflow command.
one_line() {
  local text
  text="$(LC_ALL=C tr -d '\000-\010\013-\037\177' <<< "$1" | awk 'NF { print; exit }')"
  text="${text//::/: :}"
  text="${text//%/ percent }"
  printf '%.200s' "$text"
}

body="${body//$'\r'/}"
first="$(awk 'NF { sub(/^[ \t]+/, ""); sub(/[ \t]+$/, ""); print; exit }' <<< "$body")"
rest="$(awk 'NF { seen++ } seen > 1 && NF { print; exit }' <<< "$body")"
case "$first" in
  on)
    if [ -z "$rest" ]; then say on "$commit" ""; else say off "$commit" "the file says on and then more, so it is not on"; fi
    ;;
  off) say off "$commit" "$(one_line "${rest:-no reason is written}")" ;;
  *) say off "$commit" "the file says neither on nor off: $(one_line "$first")" ;;
esac
