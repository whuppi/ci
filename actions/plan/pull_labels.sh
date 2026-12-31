#!/usr/bin/env bash
# The labels a pull request has now, read from GitHub and not from the event.
#
# No label starts a run, and a run keeps the event it was started by, however often
# it is run again. So a label added since is only seen by asking: that is how a
# person gets the rows of a test label for the commit that stands, by running all
# jobs again.
#
# RESULT_FILE takes labels=<a JSON array of text> and read=true or read=false. A read
# that fails, passes PLAN_LABELS_LIMIT or answers no labels is read=false, with the
# event's own labels; classes.sh then takes every class and resolve_runners.sh hosted
# runners, since a label nobody could read may have asked for either. A run of
# another event has no labels of its own to read: it passes on what it was given.
#
# Inputs come in the environment:
#   EVENT         the event name (github.event_name)
#   EVENT_LABELS  the event's label names, a JSON array of text; empty or null for none
#   PULL_NUMBER   the pull request's number
#   REPOSITORY    owner/name
#   GH_TOKEN      read by gh; in a private repository it needs pull-requests: read
#   PLAN_LABELS_LIMIT  the seconds the read may take (default 60)
set -euo pipefail

: "${PLAN_LABELS_LIMIT:=60}"   # reading a pull request's labels
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"

labels="${EVENT_LABELS:-}"
if [ -z "$labels" ] || [ "$labels" = null ]; then labels='[]'; fi
# One line, for the result file; classes.sh refuses what is not an array of text.
labels="$(jq -c . <<< "$labels")" || { echo "::error::plan: labels are not JSON: $labels" >&2; exit 1; }

read=true
if [ "${EVENT:-}" = pull_request ]; then
  if [ -n "${PULL_NUMBER:-}" ] && live="$(BOUNDED_SUBJECT=plan bounded_out "$PLAN_LABELS_LIMIT" \
      gh api "repos/$REPOSITORY/pulls/$PULL_NUMBER" --jq '.labels | map(.name) | tojson')" && [ -n "$live" ]; then
    labels="$live"
  else
    read=false
  fi
fi
write_result labels "$labels"
write_result read "$read"
