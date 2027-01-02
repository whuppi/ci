#!/usr/bin/env bash
# The table job ids this run takes, printed as a sorted JSON array of text:
# every job of the plan table whose class the run takes, minus the jobs whose
# grant writes (same_repository) when the run is a pull request from a fork, and
# minus the jobs whose rows need the image key (needs_key) when the run holds none.
# A pull request is from a fork unless its head repository is the repository
# the workflow runs in; an empty head repository (a deleted fork) is a fork,
# as resolve_runners.sh decides. A run whose every changed file is unread
# (UNREAD_ONLY) takes of these only the jobs whose rows keep the unread files; a
# table that does not say which those are, written before the field was, names none.
#
# A pull request from a fork is a stranger's: its own run holds no key. There the
# jobs whose rows need it are left out, with a notice that says where they run. The
# strangers' workflow (STRANGERS true) is the base branch's, on pull_request_target:
# it takes exactly those jobs, of every class, when the pull request is from a fork,
# and none otherwise. Every other run decides by what it holds: with the key it runs
# the rows, without it a pull request of this repository is red, but one whose run
# Dependabot started, which GitHub gives no secret, leaves them out with the notice.
# Inputs come in the environment:
#   TABLE       the plan table (default tool/support.plan.json)
#   CLASSES     the run's classes, a JSON array of text (classes.sh prints it)
#   UNREAD_ONLY true for such a run (classes.sh reports it as unread), else false
#   EVENT       the event name (github.event_name)
#   HOLDS_KEY   true when the run holds the key of a machine's image; anything else is not
#   STRANGERS     true in the strangers' workflow, else false
#   DRAFT         true when the pull request is a draft; the strangers' workflow, which
#                 takes rows of every class, takes none of them then
#   ACTOR       the login that caused the run (github.actor)
#   REPOSITORY  owner/name the workflow runs in
#   HEAD_REPO   owner/name the pull request's head branch lives in
#   RELEASE     the version whose release the merge of this pull request starts, empty
#               for none. Then one notice says the version and what the run
#               costs: its jobs for each class and runner label, as the table counts them
# Needs jq. A table or a classes answer that is not what it should be exits 1.
set -euo pipefail

table="${TABLE:-tool/support.plan.json}"
classes="${CLASSES:-[]}"
unread_only="${UNREAD_ONLY:-false}"

[ -f "$table" ] || { echo "::error::plan: the plan table $table is missing" >&2; exit 1; }
jq -e '.jobs | type == "array"' "$table" > /dev/null 2>&1 \
  || { echo "::error::plan: the plan table $table has no jobs array" >&2; exit 1; }
jq -e 'type == "array" and all(.[]; type == "string")' <<< "$classes" > /dev/null 2>&1 \
  || { echo "::error::plan: the classes are not a JSON array of text: $classes" >&2; exit 1; }
case "$unread_only" in
  true | false) ;;
  *) echo "::error::plan: UNREAD_ONLY is true or false, not '$unread_only'" >&2; exit 1 ;;
esac

strangers_mode="${STRANGERS:-false}"
case "$strangers_mode" in
  true | false) ;;
  *) echo "::error::plan: STRANGERS is true or false, not '$strangers_mode'" >&2; exit 1 ;;
esac

fork=false
if [ "${EVENT:-}" = pull_request ] || [ "${EVENT:-}" = pull_request_target ]; then
  if ! { [ -n "${REPOSITORY:-}" ] && [ "${HEAD_REPO:-}" = "$REPOSITORY" ]; }; then
    fork=true
  fi
fi

holds=false
[ "${HOLDS_KEY:-}" != true ] || holds=true

stranger="$fork"

if [ "$strangers_mode" = true ]; then
  if [ "${DRAFT:-false}" = true ]; then
    echo '[]'
    exit 0  # passes: a draft runs no row, as classes.sh says
  fi
  if [ "$stranger" != true ]; then
    echo "::notice::plan: this pull request is from this repository, so its own run decides whether these rows run; none here" >&2
    echo '[]'
    exit 0  # passes: the rows are the own run's, which the gate of that workflow judges
  fi
  jq -c '[.jobs[] | select((.needs_key // false) and (.same_repository | not) and (.draw == null)) | .id] | sort' "$table"
  exit 0  # passes: the rows of a stranger's pull request that need the key
fi

taken="$(jq -c --argjson classes "$classes" --argjson fork "$fork" --argjson unread_only "$unread_only" --argjson holds "$holds" '
  [ .jobs[]
    | select((.strangers_only // false) | not)
    | select(.class as $c | $classes | index($c) != null)
    | select(($fork | not) or (.same_repository | not))
    | select($holds or ((.needs_key // false) | not))
    | select(($unread_only | not) or .unread == "keep")
    | .id
  ] | sort' "$table")"

if [ -n "${RELEASE:-}" ]; then
  cost="$(jq -r --argjson taken "$taken" '
    def total: to_entries | map(.value) | add // 0;
    [ .jobs[] | select(.id as $id | $taken | index($id) != null) | {class, runners: (.runners // {})} ]
    | group_by(.class)
    | map({class: .[0].class, runners: (map(.runners | to_entries) | add | group_by(.key)
        | map({key: .[0].key, value: (map(.value) | add)}) | from_entries)})
    | map(select(.runners | total > 0))
    | "\(map(.runners | total) | add // 0) jobs: "
      + (map("\(.class) \(.runners | total) (" + (.runners | to_entries | map("\(.key) \(.value)") | join(", ")) + ")") | join(", "))
  ' "$table")"
  echo "::notice::plan: the merge of this pull request starts the release of $RELEASE, so it takes every class, $cost" >&2
fi
if [ "$holds" != true ]; then
  left="$(jq -r --argjson classes "$classes" '
    [.jobs[] | select((.needs_key // false) and ((.strangers_only // false) | not) and (.class as $c | $classes | index($c) != null)) | (.runners // {}) | to_entries[].value] | add // 0' "$table")"
  # A job that needs the key and states no runners counts too: the plan drops it all the same.
  dropped="$(jq -r --argjson classes "$classes" '
    [.jobs[] | select((.needs_key // false) and ((.strangers_only // false) | not) and (.class as $c | $classes | index($c) != null))] | length' "$table")"
  if [ "$dropped" -gt 0 ]; then
    # A pull request of this repository is given the organization's secret, so a run
    # of one without it is a fault: a green gate would stand for rows that no run ran.
    if [ "${EVENT:-}" = pull_request ] && [ "$stranger" != true ] && [ "${ACTOR:-}" != "dependabot[bot]" ]; then
      echo "::error::plan: $dropped jobs need the image key and this run of a pull request of this repository holds none: give the organization secret MACOS_VM_IMAGE_KEY to this repository (the organization's Actions secrets page), and pass holds-key: \${{ secrets.MACOS_VM_IMAGE_KEY != '' }} to the plan" >&2
      exit 1
    fi
    where="they run where the image key is"
    if [ "$stranger" = true ]; then where="they run in the strangers' workflow, after the approval of its environment"; fi
    [ "$left" -eq 0 ] ||
      echo "::notice::plan: $left rows need the image key, which this run does not hold, and are left out: $where; never on a hosted Mac" >&2
  fi
fi
echo "$taken"
