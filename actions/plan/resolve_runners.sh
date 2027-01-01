#!/usr/bin/env bash
# Resolve runners: prints nothing a caller parses; writes `runners` and `own`
# to the file RESULT_FILE names (the action sets it to GITHUB_OUTPUT). Inputs come by environment: INPUTS_VARIABLES (JSON object),
# INPUTS_LABELS (space-separated hosted labels, each a label or a pair
# `<label>><machine>` of tool/support_matrix/data/places.json), INPUTS_VIRTUAL_MACS (on, off
# or empty, which takes the variable VIRTUAL_MACS, and that empty the key `virtual_macs` of the
# plan table TABLE, absent is off; default tool/support.plan.json), INPUTS_HOLDS_KEY (true when
# this run holds the key of a machine's image), INPUTS_MAX_AGE (seconds), INPUTS_OWN (true, false
# or empty), EVENT, PR_LABELS, LABELS_READ (false when they could not be read), INPUTS_HOSTED_LABEL, REPO (the repository the workflow
# runs in) and HEAD_REPO (the repository the pull request's head branch lives
# in), PR_AUTHOR (the pull request's author) and RUN_ACTOR (whose push or click made
# the run), all used when INPUTS_OWN is empty, and NOW for tests. PLACES_FILE names the
# table of places for a test.
#
# A pair is answered by, in this order: an own machine that stands in for the label; else
# the host of the pair's machine, when the switch is on, the pull request does not carry the
# hosted label, and the machine needs no key or the run holds it; else the label.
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

# The switch for our machines: the input, else the variable, else the plan table (the model's
# `virtual_macs`, which reaches a fork's run, where the variables are empty); anything but on,
# off or nothing is a mistake, so that a mistyped switch never reads as off.
table="${TABLE:-tool/support.plan.json}"
[ -f "$table" ] || { echo "::error::plan: the plan table $table is missing" >&2; exit 1; }
table_switch="$(jq -r 'if has("virtual_macs") | not then "off"
  elif .virtual_macs == true then "on"
  elif .virtual_macs == false then "off"
  else "bad" end' "$table" 2>/dev/null)" || table_switch=bad
[ "$table_switch" != bad ] || { echo "::error::plan: the plan table $table has a virtual_macs that is not true or false" >&2; exit 1; }
switch="${INPUTS_VIRTUAL_MACS:-}"
source_name="the input virtual-macs"
if [ -z "$switch" ]; then
  switch="$(jq -r '.VIRTUAL_MACS // "" | tostring' <<<"$variables")"
  source_name="the variable VIRTUAL_MACS"
fi
if [ -z "$switch" ]; then
  switch="$table_switch"
  source_name="the plan table $table"
fi
case "$switch" in
  on | off) ;;
  *) echo "::error::plan: $source_name is '$switch'; it is on or off" >&2; exit 1 ;;
esac
# The hosted label on a pull request keeps every row on its label; labels that could not
# be read may include it.
hosted_only=false
if [ "${EVENT:-}" = pull_request ]; then
  if [ "${LABELS_READ:-true}" != true ] || jq -e --arg l "$hosted_label" '(. // []) | index($l)' >/dev/null 2>&1 <<<"${PR_LABELS:-null}"; then
    hosted_only=true
  fi
fi

runners='{}'
own=""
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
    why=""
    if [ "$switch" != on ]; then why="$source_name says off"
    elif [ "$hosted_only" = true ]; then why="the pull request carries the label $hosted_label"
    elif [ "$secret" = true ] && [ "${INPUTS_HOLDS_KEY:-}" != true ]; then why="this run holds no image key"
    fi
    if [ -z "$why" ]; then
      value="$(jq -n --arg h "$host" '$h')"
      echo "::notice::plan: machine $machine: on by $source_name, the rows of $label run on it, on $host" >&2
    else
      echo "::notice::plan: machine $machine: off, $why" >&2
    fi
  fi
  runners=$(jq -c --arg l "$entry" --argjson v "$value" '. + {($l): $v}' <<<"$runners")
done

write_result runners "$runners"
write_result own "$own"
echo "plan: runners $runners" >&2
