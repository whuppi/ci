#!/usr/bin/env bash
# The classes a run takes part in, printed as a JSON array of text, in the
# order the classes are listed in tool/labels_kinds.json (base portability
# pairwise ahead), none twice. Inputs come in the environment:
#   EVENT        the event name (github.event_name)
#   ACTION       the event's action (github.event.action); on synchronize a
#                request label from before the push adds nothing
#   SCHEDULE     a schedule run's cron string (github.event.schedule), empty for
#                any other event
#   BASE_REF     a pull request's target branch
#   LABELS       the label names the pull request has now, as a JSON array of
#                text, or empty or the JSON null (both mean no labels)
#   LABELS_READ  false when pull_labels.sh could not read them (default true)
#   EVENT_LABELS the label names of the event, in the same form
#   RUN_ATTEMPT  which attempt of the run this is (github.run_attempt, default 1)
#   DRAFT        true when the pull request is a draft (github.event.pull_request.draft)
#   INPUTS_PROD_BRANCH  the production branch (default prod)
#   UNREAD       the unread gitignore patterns, one a line, empty for none
#   UNREAD_AT_RELEASE  rows (the default) or reduce, see below
#   PULL_NUMBER  the pull request's number, read when UNREAD is set
#   REPOSITORY   owner/name
#   GH_TOKEN     read by gh
#   PLAN_FILES_LIMIT  the seconds the pull request's file listing may
#                take (default 60)
#   PLAN_STARTS_RELEASE  for the offline test, the script that answers whether a
#                merge starts a release (default starts_release.sh beside this)
# The classes and the request labels come from tool/labels_kinds.json and
# tool/labels.json: a request label's `adds` names the classes it starts, and
# "every class" names all of them. The classes are what the pull request's
# state asks for (its base, its labels, its files), never fewer because of the
# action that started the run: GitHub's required checks read the newest run of
# a workflow on a commit, so each run's gate answers for the whole pull request.
# The rule, in this order:
#   a pull_request or pull_request_target that is a draft: no class, so no row,
#     whatever its base, labels or files; one notice says what starts them.
#     "Ready for review" is an event of its own, whose run takes the classes of
#     the pull request then. A draft's run that is started again reads the draft's
#     event again, and still takes none.
#   workflow_dispatch: all classes. A person starting the run asked for the
#     whole gate.
#   schedule: a cron that names a weekday but no day of the month (a weekly
#     run) takes the classes every pull request takes; any other schedule (a
#     monthly run, one the cron of this repository does not know) takes all.
#   a pull_request whose BASE_REF is INPUTS_PROD_BRANCH: all classes.
#   any other event: the classes every pull request takes.
#   then, on a pull_request whose merge starts a release (starts_release.sh asks
#     the release tool), into whatever branch: all classes, and the run is
#     never reduced. A release is not cut from a run that left something out.
#     When it cannot be told, the run takes all classes too, and a notice says
#     so. UNREAD_AT_RELEASE=reduce leaves a release of unread files alone
#     reduced as any text change is; a repository that sets it says why.
#   then, on a pull_request, each request label adds its classes alone, and
#     one notice names the request labels that were read. A label that adds
#     nothing new says so in a notice. On new commits (ACTION synchronize) a
#     request label the event already had adds nothing: triage.yml takes it off
#     in answer to the same push, since a label asks for rows on the commits it
#     was added to. That holds for the first attempt alone: a later one is
#     started when triage has long answered, so a label that is there then was
#     added again. When the labels could not be read, all classes: a request
#     label may be among them, and the run must not be smaller for it.
#     A request label on any other event is ignored and says so.
#   then, on a pull_request or pull_request_target with UNREAD set, when every
#     changed file (and every renamed file's old name) matches an UNREAD
#     pattern, the labels were read and none asks for rows, the run is unread: its
#     classes stay, and jobs.sh takes of them only the jobs whose rows keep the
#     unread files. No other row can see the change, since every other row
#     deletes those files (actions/row-setup/drop_unread.sh). A pull request with
#     no files is not unread. On doubt the run is not reduced, and a notice
#     says why: a listing or a count that fails, or a listing shorter than the
#     pull request (GitHub lists at most 3000 files).
# RESULT_FILE, when it is set, takes the results unread=true or unread=false, and
# release=<version>, empty for a run that is no release.
# LABELS that is not a JSON array of text exits 1. Needs jq.
set -euo pipefail

event="${EVENT:-}"
schedule="${SCHEDULE:-}"
prod="${INPUTS_PROD_BRANCH:-prod}"
labels="${LABELS:-}"
labels_read="${LABELS_READ:-true}"
event_labels="${EVENT_LABELS:-}"
attempt="${RUN_ATTEMPT:-1}"
unread="${UNREAD:-}"
at_release="${UNREAD_AT_RELEASE:-rows}"
: "${PLAN_FILES_LIMIT:=60}"   # listing a pull request's files

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"
table="$here/../../tool/labels.json"
kinds="$here/../../tool/labels_kinds.json"

known="$(jq -r '.classes[].name' "$kinds" | tr '\n' ' ')"
known="${known% }"
always="$(jq -r '.classes[] | select(.taken_by == "every pull request") | .name' "$kinds" | tr '\n' ' ')"

if [ "$labels" = null ]; then labels=""; fi
if [ -z "$event_labels" ]; then event_labels=null; fi

if [ -n "$labels" ]; then
  if ! jq -e 'type == "array" and all(.[]; type == "string")' <<< "$labels" > /dev/null 2>&1; then
    echo "::error::plan: labels are not a JSON array of text: $labels" >&2
    exit 1
  fi
fi

case "$at_release" in
  rows | reduce) ;;
  *) echo "::error::plan: unread-at-release is rows or reduce, not '$at_release'" >&2; exit 1 ;;
esac

if [ "${DRAFT:-false}" = true ] && { [ "$event" = pull_request ] || [ "$event" = pull_request_target ]; }; then
  echo '::notice::plan: this pull request is a draft, so no row runs; "Ready for review" starts the rows' >&2
  write_result unread false
  write_result release ""
  echo '[]'
  exit 0  # passes: a draft takes no class
fi

chosen=""

# add <class>: put a class in the set, once.
add() {
  case " $chosen " in
    *" $1 "*) ;;
    *) chosen="$chosen $1" ;;
  esac
}

all_classes() {
  local c
  for c in $known; do add "$c"; done
}

always_classes() {
  local c
  for c in $always; do add "$c"; done
}

# pull_files: the pull request's files, one a line: `file<TAB><name>`, and
# `old<TAB><name>` after it for the old name of a renamed one. A listing that
# fails or ends at the limit exits 1.
pull_files() {
  BOUNDED_SUBJECT=plan bounded_out "$PLAN_FILES_LIMIT" \
    gh api --paginate "repos/$REPOSITORY/pulls/$PULL_NUMBER/files" \
    --jq '.[] | "file\t" + .filename, (.previous_filename // empty | "old\t" + .)'
}

# pull_count: how many files GitHub says the pull request changes.
pull_count() {
  BOUNDED_SUBJECT=plan bounded_out "$PLAN_FILES_LIMIT" \
    gh api "repos/$REPOSITORY/pulls/$PULL_NUMBER" --jq '.changed_files'
}

# full <why>: says why the run is not reduced.
full() {
  echo "::notice::run classes: $1, so the run is not reduced" >&2
}

# every_file_unread <names>: exits 0 when every name matches an UNREAD
# pattern, 1 when one does not. The patterns are the .gitignore of an empty
# repository, and git check-ignore decides, so the meaning is the deletion's
# (actions/row-setup/drop_unread.sh). A git failure exits 1 with its error.
every_file_unread() {
  local names="$1" probe matched status=0 count_names count_matched
  if [ -z "$names" ]; then return 1; fi
  probe="$(mktemp -d)"
  git init -q "$probe"
  printf '%s\n' "$unread" > "$probe/.gitignore"
  matched="$(git -C "$probe" check-ignore --no-index --stdin <<< "$names")" || status=$?
  rm -rf "${probe:?}"
  if [ "$status" -gt 1 ]; then
    echo "::error::plan: git could not match the unread patterns (exit $status)" >&2
    exit 1
  fi
  count_names="$(grep -c . <<< "$names" || true)"
  count_matched="$(grep -c . <<< "$matched" || true)"
  [ "$count_names" -gt 0 ] && [ "$count_matched" -eq "$count_names" ]
}

if [ "$event" = workflow_dispatch ]; then
  all_classes
elif [ "$event" = schedule ]; then
  # A cron of five fields naming a weekday but no day of the month is the
  # weekly run: the classes every pull request takes, on the images of the week.
  weekly=false
  read -r _f1 _f2 _f3 _f4 _f5 _rest <<EOF
$schedule
EOF
  if [ "${_f3:-}" = "*" ] && [ -n "${_f5:-}" ] && [ "$_f5" != "*" ]; then
    weekly=true
  fi
  if [ "$weekly" = true ]; then
    always_classes
  else
    all_classes
  fi
elif { [ "$event" = pull_request ] && [ "${BASE_REF:-}" = "$prod" ]; }; then
  all_classes
else
  always_classes
fi

if [ "$event" = pull_request ]; then
  if [ "$labels_read" = true ]; then
    asked="$(jq -r --argjson have "${labels:-[]}" 'map(select(.kind == "request") | .name) | map(select(. as $n | $have | index($n) != null)) | join(", ")' "$table")"
    echo "::notice::run classes: test labels read from the pull request: ${asked:-none}. One that is added later counts from the next run on" >&2
  else
    all_classes
    echo "::notice::run classes: could not read the labels of the pull request, so the run takes every class: a test label may be on it" >&2
  fi
fi

# requested: the request labels that started rows, in the order given.
requested=""
if [ -n "$labels" ]; then
  while IFS= read -r label; do
    adds="$(jq -c --arg n "$label" 'map(select(.kind == "request" and .name == $n)) | .[0].adds // empty' "$table")"
    [ -n "$adds" ] || continue
    if [ "$event" != pull_request ]; then
      echo "::notice::run classes: label $label changes no rows on this run: only a pull request's labels choose rows" >&2
      continue
    fi
    if [ "${ACTION:-}" = synchronize ] && [ "$attempt" = 1 ] \
        && jq -e --arg l "$label" '(. // []) | index($l) != null' <<< "$event_labels" > /dev/null; then
      echo "::notice::run classes: label $label was added before these commits and is taken off, so it changes no rows; to run its rows on them, add it again and re-run all jobs once this run has ended" >&2
      continue
    fi
    requested="$requested $label"
    before="$chosen"
    if [ "$adds" = '"every class"' ]; then
      all_classes
    else
      for c in $(jq -r '.[]' <<< "$adds"); do add "$c"; done
    fi
    if [ "$chosen" = "$before" ]; then
      echo "::notice::run classes: label $label changes no rows on this run: every class it asks for already runs" >&2
    fi
  done < <(jq -r '.[]' <<< "$labels")
fi

is_unread=false
if { [ "$event" = pull_request ] || [ "$event" = pull_request_target ]; } && [ -n "$unread" ] && [ "$labels_read" = true ]; then
  if ! files="$(pull_files)"; then
    full "could not list the files of pull request ${PULL_NUMBER:-}"
  elif every_file_unread "$(cut -f2- <<< "$files")"; then
    count="$(grep -c '^file' <<< "$files" || true)"
    if [ -n "$requested" ]; then
      echo "::notice::run classes: every changed file is unread ($count files); rows run because of$requested" >&2
    elif ! said="$(pull_count)" || ! [[ "$said" =~ ^[0-9]+$ ]]; then
      full "could not count the files of pull request ${PULL_NUMBER:-}"
    elif [ "$count" -lt "$said" ]; then
      full "GitHub lists $count of the $said files of the pull request"
    else
      is_unread=true
      echo "::notice::run classes: every changed file is unread ($count files), so only the rows that keep the unread files run" >&2
    fi
  fi
fi

# A release is asked for last: it overrides the reduction above.
release=""
if [ "$event" = pull_request ] && ! { [ "$is_unread" = true ] && [ "$at_release" = reduce ]; }; then
  if ! release="$(bash "${PLAN_STARTS_RELEASE:-$here/starts_release.sh}")"; then
    release=""
    all_classes
    is_unread=false
    echo "::notice::run classes: could not tell whether the merge starts a release, so the run takes every class" >&2
  elif [ -n "$release" ]; then
    all_classes
    is_unread=false
  fi
fi
write_result unread "$is_unread"
write_result release "$release"

out=""
for c in $known; do
  case " $chosen " in
    *" $c "*) out="$out $c" ;;
  esac
done
out="${out# }"
jq -cn --arg list "$out" 'if $list == "" then [] else $list | split(" ") end'
