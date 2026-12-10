#!/usr/bin/env bash
# resolve.sh <keys file>: turn a matrix row into the inputs of a run. In the
# environment:
#   ROW    the row, a JSON object as text, or empty
#   EXTRA  keys the caller declares its own, separated by spaces
#   REQUIRE_MAKE  "true" when the caller needs a make target
#   IN_<KEY>  for each read key, the single input's value (upper case, - as _);
#             a missing one counts as empty
# The keys file is tool/row_keys.txt: row fields first, then, after the line
# that starts "# Read keys", the keys that are read. For each read key one
# output goes to $GITHUB_OUTPUT: the row's value when the row has the key,
# else IN_<KEY>. A key of the row that is in neither part of the file nor in
# EXTRA exits 1, and so does a missing make target when REQUIRE_MAKE is true. Nothing is written
# when the exit is not 0.
set -euo pipefail

keys_file="${1:?usage: resolve.sh <keys file>}"
[ -f "$keys_file" ] || { echo "::error::row: no keys file at $keys_file" >&2; exit 1; }

fields=""
reads=""
part=fields
seen_reads=false
while IFS= read -r line || [ -n "$line" ]; do
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  case "$line" in
    "# Read keys"*) part=reads; seen_reads=true; continue ;;
    "#"* | "") continue ;;
  esac
  if [ "$part" = reads ]; then reads="$reads $line"; else fields="$fields $line"; fi
done < "$keys_file"
if [ "$seen_reads" != true ]; then
  echo "::error::row: $keys_file has no \"# Read keys\" heading" >&2
  exit 1
fi

row="${ROW:-}"
if [ -z "$row" ]; then row='{}'; fi
if [ "$(jq -r 'type' <<< "$row" 2>/dev/null || true)" != object ]; then
  echo "::error::row: the row is not a JSON object" >&2
  exit 1
fi

known="$fields $reads ${EXTRA:-}"
known_json="$(printf '%s\n' $known | jq -R -s 'split("\n") | map(select(. != ""))')"
unknown="$(jq -r --argjson known "$known_json" '[keys_unsorted[] | select(. as $k | $known | index($k) | not)] | .[0] // empty' <<< "$row")"
if [ -n "$unknown" ]; then
  echo "::error::row: \"$unknown\" is not a known key" >&2
  echo "known keys: $(printf '%s ' $known)" >&2
  exit 1
fi

out=""
make_value=""
for key in $reads; do
  var="IN_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
  value="${!var:-}"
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
done

if [ "${REQUIRE_MAKE:-}" = true ] && [ -z "$make_value" ]; then
  echo "::error::row: no make target" >&2
  exit 1
fi
printf '%s' "$out" >> "$GITHUB_OUTPUT"
