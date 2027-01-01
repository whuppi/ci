#!/usr/bin/env bash
# Resolve runners: prints nothing a caller parses; writes `runners` and `own`
# to the file RESULT_FILE names (the action sets it to GITHUB_OUTPUT). Inputs come by environment: INPUTS_VARIABLES (JSON object),
# INPUTS_LABELS (space-separated hosted labels, each a label or a pair
# `<label>><machine>` of tool/support_matrix/data/places.json), TABLE (the plan table, default
# tool/support.plan.json, whose `virtual_macs` is the switch of the virtual Macs),
# INPUTS_VIRTUAL_MACS (on or off, the manual run of whuppi/ci's own checks alone; empty takes
# the table's answer), INPUTS_BRAKE (the repository whose brake is read when the switch is on,
# default whuppi/ci, `none` for no brake; tool/ci/brake.sh), BRAKE_TOKEN (the token that reads
# it, may be empty), INPUTS_HOLDS_KEY (true when this run holds the key of a machine's image),
# INPUTS_MAX_AGE (seconds), INPUTS_OWN (true, false or empty), EVENT, PR_LABELS, LABELS_READ
# (false when they could not be read), INPUTS_HOSTED_LABEL, REPO (the repository the workflow
# runs in) and HEAD_REPO (the repository the pull request's head branch lives in), PR_AUTHOR
# (the pull request's author) and RUN_ACTOR (whose push or click made the run), all used when
# INPUTS_OWN is empty, and NOW for tests. PLACES_FILE names the table of places for a test.
#
# A pair is answered by, in this order: an own machine that stands in for the label; else the
# host of the pair's machine, when the switch is on, the brake is not pulled and the machine
# needs no key or the run holds it; else the label. The hosted label on a pull request keeps
# an own machine away and moves no row out of a virtual Mac. Beside the labels the answer holds
# `_switch`, the switch's decision as a sentence, when any row has a machine.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"
# The hosted label is the table's label of the hosted role unless a caller names one.
hosted_label="${INPUTS_HOSTED_LABEL:-}"
[ -n "$hosted_label" ] || hosted_label="$(jq -r '.[] | select(.role == "hosted") | .name' "$here/../../tool/labels.json")"

places="${PLACES_FILE:-$here/../../tool/support_matrix/data/places.json}"
now="${NOW:-$(date +%s)}"
variables="${INPUTS_VARIABLES:-}"
[ -n "$variables" ] || variables='{}'
jq -e 'type == "object"' >/dev/null <<<"$variables" || { echo "::error::plan: variables is not a JSON object" >&2; exit 1; }

# Every machine's heartbeat, as text someone else wrote: anything that is not
# the expected shape, or is old, or is in the future, is dropped. The newest
# heartbeat first, so two machines that stand in for one label never mix.
beats=$(jq -c --argjson now "$now" --argjson max "$INPUTS_MAX_AGE" '
  [ to_entries[]
    | select(.key | startswith("OWN_RUNNER_"))
    | (.value | if type == "string" then (try fromjson catch null) else . end)
    | select(type == "object")
    | select((.seen | type) == "number" and (.labels | type) == "array" and (.for | type) == "array")
    | select(.seen > 0 and ($now - .seen) >= 0 and ($now - .seen) <= $max)
    | select((.labels | length) > 0 and all(.labels[]; type == "string" and length > 0))
    | select(all(.for[]; type == "string"))
  ] | sort_by(-.seen)' <<<"$variables")

# Whether an own machine may be used: INPUTS_OWN says so, or, when it is empty, the
# run does: a pull request without the INPUTS_HOSTED_LABEL. PR_LABELS is the JSON
# list of the label names the pull request has now (null outside a pull request);
# when they could not be read, the hosted label may be among them, so no own machine.
own_allowed="${INPUTS_OWN:-}"
if [ -z "$own_allowed" ]; then
  own_allowed=false
  if [ "${EVENT:-}" = pull_request ] && [ "${LABELS_READ:-true}" = true ] \
     && ! jq -e --arg l "$hosted_label" '(. // []) | index($l)' >/dev/null 2>&1 <<<"${PR_LABELS:-null}"; then
    # A pull request from another repository runs that repository's code, so
    # it never reaches an own machine. An empty HEAD_REPO (a deleted fork) is
    # another repository too.
    if [ -n "${REPO:-}" ] && [ "${HEAD_REPO:-}" = "$REPO" ]; then
      # A branch of this repository can hold code from outside too: a bot's bump of a
      # dependency, or another member's push. So the organization lists the people whose
      # code its machine runs, and both the author and the actor are on the list. A
      # variable that is not a JSON list of logins, or is not there, lists nobody.
      if jq -e --arg author "${PR_AUTHOR:-}" --arg actor "${RUN_ACTOR:-}" '
          (.OWN_RUNNER_AUTHORS // "" | if type == "string" then (try fromjson catch null) else . end) as $list
          | ($list | type) == "array" and all($list[]; type == "string")
            and all($author, $actor; . != "" and (ascii_downcase as $who | any($list[]; ascii_downcase == $who)))
        ' >/dev/null <<<"$variables"; then
        own_allowed=true
      else
        echo "plan: OWN_RUNNER_AUTHORS does not name both the pull request's author (${PR_AUTHOR:-unknown}) and who started this run (${RUN_ACTOR:-unknown}); hosted runners only" >&2
      fi
    else
      echo "plan: the pull request comes from another repository (${HEAD_REPO:-unknown}); hosted runners only" >&2
    fi
  fi
fi
if [ "$own_allowed" != true ]; then beats='[]'; fi

# The switch for our machines is the model's `virtual_macs`, which the plan table holds, so a
# pull request from a fork has it too. Only the manual run of whuppi/ci's own checks names
# another answer (INPUTS_VIRTUAL_MACS). The brake can turn the machines off and never on.
table="${TABLE:-tool/support.plan.json}"
[ -f "$table" ] || { echo "::error::plan: the plan table $table is missing" >&2; exit 1; }
switch="$(jq -r 'if has("virtual_macs") | not then "off"
  elif .virtual_macs == true then "on"
  elif .virtual_macs == false then "off"
  else "bad" end' "$table" 2>/dev/null)" || switch=bad
[ "$switch" != bad ] || { echo "::error::plan: the plan table $table has a virtual_macs that is not true or false" >&2; exit 1; }
decided="by the model"
case "${INPUTS_VIRTUAL_MACS:-}" in
  "") ;;
  on | off) switch="$INPUTS_VIRTUAL_MACS" decided="by the input virtual-macs" ;;
  *) echo "::error::plan: the input virtual-macs is '$INPUTS_VIRTUAL_MACS'; it is on or off" >&2; exit 1 ;;
esac

# The brake is read once, and only when a machine is about to be used: its answer says
# whether the switch's on still holds.
brake_read=""
brake_says=""
read_brake() {
  [ -z "$brake_read" ] || return 0  # passes: the brake was read for an earlier row
  brake_read=yes
  local answer state commit reason
  answer="$(BRAKE_REPO="${INPUTS_BRAKE:-}" BRAKE_TOKEN="${BRAKE_TOKEN:-}" bash "$here/../../tool/ci/brake.sh")"
  state="$(sed -n 's/^state=//p' <<< "$answer")"
  commit="$(sed -n 's/^commit=//p' <<< "$answer")"
  reason="$(sed -n 's/^reason=//p' <<< "$answer")"
  case "$state" in
    on) brake_says="" ;;
    off) brake_says="off by the brake of ${INPUTS_BRAKE:-whuppi/ci} at ${commit:0:7}: $reason" ;;
    *) brake_says="off: the brake could not be read ($reason)" ;;
  esac
  [ -z "$brake_says" ] || echo "::warning::plan: virtual Macs $brake_says; the rows run on hosted Macs" >&2
}

runners='{}'
own=""
macs_note=""
for entry in ${INPUTS_LABELS:-}; do
  label="${entry%%>*}"
  machine=""
  case "$entry" in *">"*) machine="${entry#*>}" ;; esac
  # A machine stands in for exactly the hosted labels it names: nothing is
  # inferred from a label's text, so an arm64 machine never takes an Intel row.
  value=$(jq -c --arg l "$label" '(map(select(.for | index($l))) | .[0].labels) // $l' <<<"$beats")
  if [ "$value" != "$(jq -n --arg l "$label" '$l')" ]; then
    case " $own " in *" $label "*) ;; *) own="${own:+$own }$label" ;; esac
    if [ -n "$machine" ]; then
      echo "::notice::plan: machine $machine: off, an own machine stands in for $label" >&2
    fi
  elif [ -n "$machine" ]; then
    [ -f "$places" ] || { echo "::error::plan: the table of places $places is missing" >&2; exit 1; }
    host="$(jq -r --arg m "$machine" '.machines[$m].host // ""' "$places")"
    [ -n "$host" ] || { echo "::error::plan: $entry names a machine that $places does not list" >&2; exit 1; }
    secret="$(jq -r --arg m "$machine" '.machines[$m].secret // false' "$places")"
    if [ "$switch" = on ]; then read_brake; fi
    if [ "$switch" != on ]; then note="off $decided"
    elif [ -n "$brake_says" ]; then note="$brake_says"
    else note="on $decided"
    fi
    macs_note="$note"
    why=""
    if [ "$note" != "on $decided" ]; then why="$note"
    elif [ "$secret" = true ] && [ "${INPUTS_HOLDS_KEY:-}" != true ]; then why="this run holds no image key"
    fi
    if [ -z "$why" ]; then
      value="$(jq -n --arg h "$host" '$h')"
      echo "::notice::plan: machine $machine: $note, the rows of $label run on it, on $host" >&2
    else
      echo "::notice::plan: machine $machine: off, $why" >&2
    fi
  fi
  runners=$(jq -c --arg l "$entry" --argjson v "$value" '. + {($l): $v}' <<<"$runners")
done

# The gate's summary repeats the switch's answer: it reads it from the runners, which
# every package's plan job hands on already.
if [ -n "$macs_note" ]; then runners="$(jq -c --arg n "$macs_note" '. + {"_switch": $n}' <<<"$runners")"; fi
write_result runners "$runners"
write_result own "$own"
echo "plan: runners $runners" >&2
