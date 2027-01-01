#!/usr/bin/env bash
# Turns a row into the inputs of a run; takes the keys file as its one argument.
# In the environment:
#   INPUTS_ROW    the row, a JSON object as text, or empty
#   INPUTS_ROW_EXTRA_KEYS  keys the caller declares its own, separated by spaces
#   INPUTS_ROW_OVERRIDES  a JSON object as text, or empty: its keys win over the
#                 row's, for what only the run knows (the event, the schedule);
#                 only a key the keys file marks may be named, since an override
#                 of what a row proves makes its name and the support table
#                 untrue
#   REQUIRE_MAKE  "true" when the caller needs a make target
# The keys file is tool/row_keys.txt: row fields first, then, after the line
# that starts "# Read keys", the keys that are read, each with an optional
# default after a tab (its header says the format). For each read key one
# output goes to $GITHUB_OUTPUT: the row's value when the row has the key,
# else the key's default, else empty. A key of the row that is in neither part
# of the file nor in INPUTS_ROW_EXTRA_KEYS exits 1, and so does a missing make target when
# REQUIRE_MAKE is true, and so does a row that asks for the floor SDK with fvm
# false; an fvm that is neither true nor false exits 2. Nothing is written when
# the exit is not 0.
set -euo pipefail

keys_file="${1:?usage: resolve_row.sh <keys file>}"
[ -f "$keys_file" ] || { echo "::error::row: no keys file at $keys_file" >&2; exit 1; }

fields=""
reads=""
overridable=""
read_lines=""
part=fields
seen_reads=false
while IFS= read -r line || [ -n "$line" ]; do
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  case "$line" in
    "# Read keys"*) part=reads; seen_reads=true; continue ;;
    "#"* | "") continue ;;
  esac
  if [ "$part" = reads ]; then
    case "$line" in "+"*) line="${line#+}"; overridable="$overridable ${line%%$'\t'*}" ;; esac
    reads="$reads ${line%%$'\t'*}"
    read_lines="$read_lines$line"$'\n'
  else
    fields="$fields ${line%%$'\t'*}"
  fi
done < "$keys_file"
if [ "$seen_reads" != true ]; then
  echo "::error::row: $keys_file has no \"# Read keys\" heading" >&2
  exit 1
fi

row="${INPUTS_ROW:-}"
if [ -z "$row" ]; then row='{}'; fi
if [ "$(jq -r 'type' <<< "$row" 2>/dev/null || true)" != object ]; then
  echo "::error::row: the row is not a JSON object" >&2
  exit 1
fi

# A row that a machine runs in place of its label (virtual_mac) gets the machine's keys from
# the table of places, which lies in the tree beside the keys file; the support tool writes
# the machine's name and no model writes those keys on such a row.
virtual_mac="$(jq -r '.virtual_mac // ""' <<< "$row")"
if [ -n "$virtual_mac" ]; then
  places="${PLACES_FILE:-$(dirname "$keys_file")/support_matrix/data/places.json}"
  [ -f "$places" ] || { echo "::error::row: the table of places $places is missing" >&2; exit 1; }
  machine_keys="$(jq -c --arg m "$virtual_mac" '.machines[$m].keys // empty' "$places")"
  [ -n "$machine_keys" ] || { echo "::error::row: virtual_mac names '$virtual_mac', a machine that $places does not list" >&2; exit 1; }
  row="$(jq -c --argjson keys "$machine_keys" '. + $keys' <<< "$row")"
fi

known="$fields $reads ${INPUTS_ROW_EXTRA_KEYS:-}"
known_json="$(printf '%s\n' $known | jq -R -s 'split("\n") | map(select(. != ""))')"
unknown="$(jq -r --argjson known "$known_json" '[keys_unsorted[] | select(. as $k | $known | index($k) | not)] | .[0] // empty' <<< "$row")"
if [ -n "$unknown" ]; then
  echo "::error::row: \"$unknown\" is not a known key" >&2
  echo "known keys: $(printf '%s ' $known)" >&2
  exit 1
fi

overrides="${INPUTS_ROW_OVERRIDES:-}"
if [ -n "$overrides" ]; then
  if [ "$(jq -r 'type' <<< "$overrides" 2>/dev/null || true)" != object ]; then
    echo "::error::row-overrides: not a JSON object" >&2
    exit 1
  fi
  overridable_json="$(printf '%s\n' $overridable | jq -R -s 'split("\n") | map(select(. != ""))')"
  refused="$(jq -r --argjson allowed "$overridable_json" '[keys_unsorted[] | select(. as $k | $allowed | index($k) | not)] | .[0] // empty' <<< "$overrides")"
  if [ -n "$refused" ]; then
    echo "::error::row-overrides: \"$refused\" may not be overridden" >&2
    echo "keys that may be overridden:$overridable" >&2
    exit 1
  fi
  row="$(jq -c --argjson over "$overrides" '. + $over' <<< "$row")"
fi

out=""
make_value=""
fvm_value=""
floor_value=""
while IFS=$'\t' read -r key value; do
  [ -n "$key" ] || continue
  if [ "$(jq -r --arg k "$key" 'has($k)' <<< "$row")" = true ]; then
    kind="$(jq -r --arg k "$key" '.[$k] | type' <<< "$row")"
    case "$kind" in
      string | number | boolean) ;;
      *)
        echo "::error::row: \"$key\" is $kind, not text, a number or a boolean" >&2
        exit 1
        ;;
    esac
    # The trailing x keeps $(...) from eating the value's own final newlines.
    value="$(jq -j --arg k "$key" '.[$k] | tostring' <<< "$row"; printf x)"
    value="${value%x}"
  fi
  [ "$key" = make ] && make_value="$value"
  [ "$key" = fvm ] && fvm_value="$value"
  [ "$key" = fvm-floor ] && floor_value="$value"
  case "$value" in
    *$'\n'*)
      delim="ROW_$RANDOM$RANDOM$RANDOM$RANDOM"
      while case "$value" in *"$delim"*) true ;; *) false ;; esac; do
        delim="ROW_$RANDOM$RANDOM$RANDOM$RANDOM"
      done
      out="$out$key<<$delim"$'\n'"$value"$'\n'"$delim"$'\n'
      ;;
    *) out="$out$key=$value"$'\n' ;;
  esac
done <<< "$read_lines"

if [ "${REQUIRE_MAKE:-}" = true ] && [ -z "$make_value" ]; then
  echo "::error::row: no make target" >&2
  exit 1
fi
case " $reads " in
  *" fvm "*)
    case "$fvm_value" in
      true | false) ;;
      *)
        echo "::error::row: fvm is true or false, not '$fvm_value'" >&2
        exit 2
        ;;
    esac
    ;;
esac
if [ "$fvm_value" = false ] && [ "$floor_value" = true ]; then
  echo "::error::row: fvm-floor: true needs fvm: true, since the fvm capability installs the floor SDK" >&2
  exit 1
fi
printf '%s' "$out" >> "$GITHUB_OUTPUT"
