#!/usr/bin/env bash
# The classes a run takes part in, printed as a JSON array of text, in the
# order base portability pair-wise ahead, none twice. Inputs come in the
# environment:
#   EVENT        the event name (github.event_name)
#   SCHEDULE     a schedule run's cron string (github.event.schedule), empty for
#                any other event
#   BASE_REF     a pull request's target branch
#   LABELS       the pull request's label names as a JSON array of text, or
#                empty or the JSON null (both mean no labels)
#   INPUTS_PROD_BRANCH  the production branch (default prod)
#   UNREAD       the unread gitignore patterns, one a line, empty for none
#   PULL_NUMBER  the pull request's number, read when UNREAD is set
#   REPOSITORY   owner/name, read when UNREAD is set
#   GH_TOKEN     read by gh when UNREAD is set
#   RUN_CLASSES_FILES_LIMIT  the seconds the pull request's file listing may
#                take (default 60)
# The rule, in this order:
#   workflow_dispatch: all four. A person starting the run asked for the
#     whole gate.
#   schedule: a cron that names a weekday but no day of the month (a weekly
#     run) takes base and portability; any other schedule (a monthly run, one
#     the cron of this repository does not know) takes all four.
#   a pull_request whose BASE_REF is INPUTS_PROD_BRANCH: all four.
#   any other event: base portability.
#   then, on a pull_request, each label adds its class: test-pair-wise adds
#   pair-wise, test-ahead adds ahead, test-all adds both.
#   then, on a pull_request or pull_request_target with UNREAD set, when every
#   changed file (and every renamed file's old name) matches an UNREAD
#   pattern, no class at all: the answer is [] and a notice says so. A pull
#   request with no files is not unread, and a failed listing exits 1.
# LABELS that is not a JSON array of text exits 1. Needs jq when LABELS is
# not empty.
set -euo pipefail

known="base portability pair-wise ahead"
event="${EVENT:-}"
schedule="${SCHEDULE:-}"
prod="${INPUTS_PROD_BRANCH:-prod}"
labels="${LABELS:-}"
unread="${UNREAD:-}"
: "${RUN_CLASSES_FILES_LIMIT:=60}"   # listing a pull request's files

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/../../tool/ci/wait_lib.sh"

if [ "$labels" = null ]; then labels=""; fi
if [ -n "$labels" ]; then
  if ! jq -e 'type == "array" and all(.[]; type == "string")' <<< "$labels" > /dev/null 2>&1; then
    echo "::error::run-classes: labels are not a JSON array of text: $labels" >&2
    exit 1
  fi
fi

has_base=false
has_portability=false
has_pair_wise=false
has_ahead=false

# add <class>: put a class in the set.
add() {
  case "$1" in
    base) has_base=true ;;
    portability) has_portability=true ;;
    pair-wise) has_pair_wise=true ;;
    ahead) has_ahead=true ;;
  esac
}

all_four() {
  local c
  for c in $known; do add "$c"; done
}

# pull_files: the names of the pull request's files, one a line, a renamed
# file's old name with its new one. A listing that fails or ends at the limit
# exits 1.
pull_files() {
  BOUNDED_SUBJECT=run-classes bounded "$RUN_CLASSES_FILES_LIMIT" \
    gh api --paginate "repos/$REPOSITORY/pulls/$PULL_NUMBER/files" \
    --jq '.[] | .filename, (.previous_filename // empty)'
}

# every_file_unread <names>: exits 0 when every name matches an UNREAD
# pattern, 1 when one does not. The patterns are the .gitignore of an empty
# repository, and git check-ignore decides, so the meaning is the deletion's
# (actions/setup/drop_unread.sh). A git failure exits 1 with its error.
every_file_unread() {
  local names="$1" probe matched status=0 count_names count_matched
  if [ -z "$names" ]; then return 1; fi
  probe="$(mktemp -d)"
  git init -q "$probe"
  printf '%s\n' "$unread" > "$probe/.gitignore"
  matched="$(git -C "$probe" check-ignore --no-index --stdin <<< "$names")" || status=$?
  rm -rf "${probe:?}"
  if [ "$status" -gt 1 ]; then
    echo "::error::run-classes: git could not match the unread patterns (exit $status)" >&2
    exit 1
  fi
  count_names="$(grep -c . <<< "$names" || true)"
  count_matched="$(grep -c . <<< "$matched" || true)"
  [ "$count_names" -gt 0 ] && [ "$count_matched" -eq "$count_names" ]
}

if [ "$event" = workflow_dispatch ]; then
  all_four
elif [ "$event" = schedule ]; then
  # A cron of five fields naming a weekday but no day of the month is the
  # weekly run: the base and portability rows on the images of the week.
  weekly=false
  read -r _f1 _f2 _f3 _f4 _f5 _rest <<EOF
$schedule
EOF
  if [ "${_f3:-}" = "*" ] && [ -n "${_f5:-}" ] && [ "$_f5" != "*" ]; then
    weekly=true
  fi
  if [ "$weekly" = true ]; then
    add base
    add portability
  else
    all_four
  fi
elif { [ "$event" = pull_request ] && [ "${BASE_REF:-}" = "$prod" ]; }; then
  all_four
else
  add base
  add portability
fi

if [ "$event" = pull_request ] && [ -n "$labels" ]; then
  while IFS= read -r label; do
    case "$label" in
      test-pair-wise) add pair-wise ;;
      test-ahead) add ahead ;;
      test-all) add pair-wise; add ahead ;;
    esac
  done < <(jq -r '.[]' <<< "$labels")
fi

if { [ "$event" = pull_request ] || [ "$event" = pull_request_target ]; } && [ -n "$unread" ]; then
  names="$(pull_files)" || {
    echo "::error::run-classes: could not list the files of pull request ${PULL_NUMBER:-}" >&2
    exit 1
  }
  if every_file_unread "$names"; then
    count="$(grep -c . <<< "$names" || true)"
    echo "::notice::run classes: every changed file is unread ($count files), so no row runs" >&2
    echo '[]'
    exit 0
  fi
fi

out=""
if [ "$has_base" = true ]; then out="$out base"; fi
if [ "$has_portability" = true ]; then out="$out portability"; fi
if [ "$has_pair_wise" = true ]; then out="$out pair-wise"; fi
if [ "$has_ahead" = true ]; then out="$out ahead"; fi
out="${out# }"
jq -cn --arg list "$out" 'if $list == "" then [] else $list | split(" ") end'
