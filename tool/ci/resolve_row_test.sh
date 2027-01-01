#!/usr/bin/env bash
# Tests of resolve_row.sh: run it with a fixed row and inputs, read the output file
# back the way the runner does, and compare. Offline.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
keys="$root/tool/row_keys.txt"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1${2:+: $2}" >&2; exit 1; }

# run <row> <extra> VAR=value...: runs resolve_row.sh into $work/out and $work/err;
# sets code to its exit status.
code=0
run() {
  local row="$1" extra="$2"
  shift 2
  : > "$work/out"
  code=0
  env -i PATH="$PATH" INPUTS_ROW="$row" INPUTS_ROW_EXTRA_KEYS="$extra" GITHUB_OUTPUT="$work/out" "$@" \
    bash "$here/resolve_row.sh" "$keys" > /dev/null 2> "$work/err" || code=$?
}

# value <key>: the value written for the key, read as the runner reads the
# file: name=value on one line, or name<<DELIM, the value's lines, DELIM.
# Prints the value and returns 0, or returns 1 when the key was not written.
value() {
  local want="$1" line name delim="" buf="" found=1 first=1
  while IFS= read -r line || [ -n "$line" ]; do
    if [ -n "$delim" ]; then
      if [ "$line" = "$delim" ]; then
        delim=""
        if [ "$name" = "$want" ]; then printf '%s' "$buf"; found=0; fi
      elif [ "$first" = 1 ]; then buf="$line"; first=0
      else buf="$buf"$'\n'"$line"
      fi
      continue
    fi
    case "$line" in
      *"<<"*)
        name="${line%%<<*}"; delim="${line#*<<}"; buf=""; first=1 ;;
      *=*)
        name="${line%%=*}"
        if [ "$name" = "$want" ]; then printf '%s' "${line#*=}"; found=0; fi ;;
    esac
  done < "$work/out"
  return $found
}

expect() { # name, key, expected value
  local got
  if got="$(value "$2"; printf x)"; then
    got="${got%x}"
    if [ "$got" = "$3" ]; then ok "$1"; else bad "$1" "$2 is \"$got\", expected \"$3\""; fi
  else
    bad "$1" "$2 was not written"
  fi
}

# An empty row gives every key's default.
run '' ''
[ "$code" = 0 ] && ok "an empty row: exit 0" || bad "an empty row: exit 0" "exit $code"
expect "an empty row: a key with no default is empty" make ""
expect "an empty row: a false default" java false
expect "an empty row: a true default" fvm true
expect "an empty row: a text default" cache auto
expect "an empty row: a default with a slash and a dash" report-json test-results/int-android.json
expect "an empty row: a dashed key with no default" rust-cache-key ""

# A row key wins over the default; a key absent from the row gets the default.
run '{"make":"row-test","java":true,"cache":"off"}' ''
expect "a row key wins over the default" make row-test
expect "a row boolean wins over the default" java true
expect "a row text wins over the default" cache off
expect "a key absent from the row gets its default" fvm true
run '{"fvm":false}' ''
expect "a row false wins over a true default" fvm false

# The defaults come from the file's second column, whatever its spacing.
dkeys="$work/keys.txt"
printf '# Keys.\n\n# Row fields.\nname\n\n# Read keys.\nplain\nwith-default\tvalue one\nempty-default\t\n  padded\tp  \n' > "$dkeys"
saved_keys="$keys"
keys="$dkeys"
run '' ''
expect "a key with no tab is empty" plain ""
expect "a default after a tab, spaces inside kept" with-default "value one"
expect "a tab with no default is empty" empty-default ""
expect "a line's outer spaces are trimmed" padded p
run '{"plain":"x","name":"n"}' ''
expect "a row key wins in a small file" plain x
keys="$saved_keys"

# Booleans and numbers become text.
run '{"make":"t","android-emulator":true,"api-level":34,"free-disk-space":false,"rust-cache-key":1.5}' ''
expect "a true boolean as text" android-emulator true
expect "a false boolean as text" free-disk-space false
expect "a number as text" api-level 34
expect "a fraction as text" rust-cache-key 1.5

# A browser key may be a floor version, as text or as a number.
run '{"make":"t","chrome":"115","firefox":126}' ''
expect "a chrome floor version as text" chrome 115
expect "a firefox floor version as a number" firefox 126

# A value with a newline round-trips.
nl=$'line one\nline two\n\nline four'
row="$(jq -n --arg v "$nl" '{make: "t", "linux-packages": $v}')"
run "$row" ''
expect "a multi-line value" linux-packages "$nl"
trail=$'a\nb\n'
row="$(jq -n --arg v "$trail" '{make: "t", "registry-cache-path": $v}')"
run "$row" ''
expect "a value that ends in a newline" registry-cache-path "$trail"
expect "the next key after a multi-line value" make t
# A value that holds the delimiter's look still round-trips.
tricky=$'x\nROW_1\nEOF\ny'
row="$(jq -n --arg v "$tricky" '{make: "t", "rust-vendor-paths": $v}')"
run "$row" ''
expect "a value with delimiter-like lines" rust-vendor-paths "$tricky"

# Unknown keys.
run '{"make":"t","chrom":true}' ''
if [ "$code" = 1 ] && grep -qF 'row: "chrom" is not a known key' "$work/err" && grep -qF 'known keys:' "$work/err"; then
  ok "an unknown key is refused and the known keys are listed"
else bad "an unknown key is refused" "exit $code: $(cat "$work/err")"; fi
if [ ! -s "$work/out" ]; then ok "an unknown key writes nothing"; else bad "an unknown key writes nothing"; fi
run '{"make":"t","mine":"x"}' 'mine other'
if [ "$code" = 0 ] && ! value mine > /dev/null; then ok "a key in INPUTS_ROW_EXTRA_KEYS is accepted and not written"
else bad "a key in INPUTS_ROW_EXTRA_KEYS is accepted and not written" "exit $code"; fi
run '{"make":"t","mine":"x"}' 'other'
[ "$code" = 1 ] && ok "a key outside INPUTS_ROW_EXTRA_KEYS is refused" || bad "a key outside INPUTS_ROW_EXTRA_KEYS is refused" "exit $code"
run '{"make":"t","name":"Android","runner":"ubuntu-24.04","timeout_minutes":30,"class":"base","portability":false}' ''
if [ "$code" = 0 ] && ! value name > /dev/null; then ok "row fields are accepted and not written"
else bad "row fields are accepted and not written" "exit $code: $(cat "$work/err")"; fi

# Values that are not text.
for pair in 'object:{"a":1}' 'array:[1]' 'null:null'; do
  kind="${pair%%:*}"
  run "{\"make\":\"t\",\"java\":${pair#*:}}" ''
  if [ "$code" = 1 ] && grep -qF '"java"' "$work/err"; then ok "a $kind value is refused and the key named"
  else bad "a $kind value is refused" "exit $code: $(cat "$work/err")"; fi
done

# A row that is not an object.
for text in '[1]' '"text"' '5' 'null' 'not json'; do
  run "$text" ''
  [ "$code" = 1 ] && ok "not an object is refused: $text" || bad "not an object is refused: $text" "exit $code"
done

# No make target.
run '' '' REQUIRE_MAKE=true
if [ "$code" = 1 ] && grep -qF 'row: no make target' "$work/err"; then ok "no make target is refused when required"
else bad "no make target is refused when required" "exit $code: $(cat "$work/err")"; fi
run '{"java":true}' '' REQUIRE_MAKE=true
[ "$code" = 1 ] && ok "a row without make is refused when required" || bad "a row without make is refused when required" "exit $code"
run '{"make":""}' '' REQUIRE_MAKE=true
[ "$code" = 1 ] && ok "a row with an empty make is refused when required" || bad "a row with an empty make is refused when required" "exit $code"
run '{"make":"t"}' '' REQUIRE_MAKE=true
[ "$code" = 0 ] && ok "a row with a make passes when required" || bad "a row with a make passes when required" "exit $code"
run '' ''
if [ "$code" = 0 ]; then expect "without REQUIRE_MAKE an empty make passes and is written empty" make ""
else bad "without REQUIRE_MAKE an empty make passes" "exit $code: $(cat "$work/err")"; fi
run '{"java":true}' '' REQUIRE_MAKE=false
[ "$code" = 0 ] && ok "REQUIRE_MAKE other than true does not require make" || bad "REQUIRE_MAKE other than true does not require make" "exit $code"

# make and args map.
run '{"make":"integration","args":"X=1"}' ''
expect "make comes from the row's make" make integration
expect "args comes from the row's args" args X=1

# Overrides: a JSON object whose keys win over the row's.
run '{"make":"t","cache":"save","java":true}' '' INPUTS_ROW_OVERRIDES='{"cache":"off"}'
expect "an override wins over the row's key" cache off
expect "a row key with no override stays" java true
run '{"make":"t"}' '' INPUTS_ROW_OVERRIDES='{"cache":"off"}'
expect "an override wins over the default" cache off
run '{"make":"t"}' '' INPUTS_ROW_OVERRIDES=''
expect "empty overrides change nothing" make t

# Only the keys tool/row_keys.txt marks with + may be overridden: a row's other
# keys say what the row proves, which its name and the support table repeat.
overridable="cache"
marked="$(sed -n 's/^+\([^[:space:]]*\).*/\1/p' "$keys" | sort | tr '\n' ' ')"
want="$(printf '%s\n' $overridable | sort | tr '\n' ' ')"
if [ "$marked" = "$want" ]; then ok "the keys marked in the keys file are the overridable one"
else bad "the keys marked in the keys file are the overridable one" "marked: $marked"; fi
for key in $overridable; do
  run "{\"make\":\"t\",\"$key\":\"from-row\"}" '' INPUTS_ROW_OVERRIDES="{\"$key\":\"from-run\"}"
  if [ "$code" = 0 ]; then expect "$key is overridden and wins over the row" "$key" from-run
  else bad "$key is overridden and wins over the row" "exit $code: $(cat "$work/err")"; fi
done
for fixed in chrome fvm-floor ios-simulator-runtime make runner timeout_minutes java name cache-sav; do
  run '{"make":"t"}' '' INPUTS_ROW_OVERRIDES="{\"$fixed\":\"x\"}"
  if [ "$code" = 1 ] && grep -qF "row-overrides: \"$fixed\" may not be overridden" "$work/err"; then ok "$fixed may not be overridden"
  else bad "$fixed may not be overridden" "exit $code: $(cat "$work/err")"; fi
done
run '{"make":"t"}' '' INPUTS_ROW_OVERRIDES='{"chrome":true}'
if grep -qF "may be overridden: $overridable" "$work/err"; then ok "the refusal lists the keys that may be overridden"
else bad "the refusal lists the keys that may be overridden" "$(cat "$work/err")"; fi
run '{"make":"t"}' 'mine' INPUTS_ROW_OVERRIDES='{"mine":1}'
if [ "$code" = 1 ] && grep -qF 'row-overrides: "mine" may not be overridden' "$work/err"; then ok "a key in INPUTS_ROW_EXTRA_KEYS may not be overridden"
else bad "a key in INPUTS_ROW_EXTRA_KEYS may not be overridden" "exit $code: $(cat "$work/err")"; fi
for text in '[1]' '"x"' 'not json'; do
  run '{"make":"t"}' '' INPUTS_ROW_OVERRIDES="$text"
  [ "$code" = 1 ] && ok "overrides that are not an object are refused: $text" || bad "overrides that are not an object are refused: $text" "exit $code"
done
run '{"make":"t"}' '' INPUTS_ROW_OVERRIDES='{"java":{"a":1}}'
if [ "$code" = 1 ] && grep -qF '"java"' "$work/err"; then ok "an override that is not text is refused and named"
else bad "an override that is not text is refused and named" "exit $code: $(cat "$work/err")"; fi

# Every read key gets an output.
run '' ''
missing=""
in_reads=false
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    "# Read keys"*) in_reads=true; continue ;;
    "#"* | "") continue ;;
  esac
  if [ "$in_reads" = true ]; then
    key="${line%%$'\t'*}"
    key="${key#+}"
    value "$key" > /dev/null || missing="$missing $key"
  fi
done < "$keys"
if [ -z "$missing" ]; then ok "every read key gets an output"; else bad "every read key gets an output" "missing:$missing"; fi

# The keys file is the one list: every steps.row.outputs.<x> that setup and run
# read is a key of its second part, and every key of that part is read by one
# of the two (row passes only the row).
listed="$(awk '/^# Read keys/{f=1;next} f && !/^#/ && NF{sub(/^\+/, "", $1); print $1}' "$keys" | sort)"
used="$(grep -ho 'steps\.row\.outputs\.[a-z0-9_-]*' "$root/actions/row-setup/action.yml" "$root/actions/row-run/action.yml" \
  | sed 's/^steps\.row\.outputs\.//' | sort -u)"
if [ -z "$used" ]; then bad "setup and run read keys of the file" "no steps.row.outputs found"
else
  unknown_used="$(comm -13 <(echo "$listed") <(echo "$used") | tr '\n' ' ')"
  unused_keys="$(comm -23 <(echo "$listed") <(echo "$used") | tr '\n' ' ')"
  if [ -z "$unknown_used" ]; then ok "every steps.row.outputs of setup and run is a read key"
  else bad "every steps.row.outputs of setup and run is a read key" "not in the file: $unknown_used"; fi
  if [ -z "$unused_keys" ]; then ok "every read key is used by setup or run"
  else bad "every read key is used by setup or run" "unused: $unused_keys"; fi
fi

# The fvm capability installs the floor SDK, so a row may not ask for the floor
# with no SDK; either alone, and both on, pass.
run '{"make":"t","fvm":false,"fvm-floor":true}' ""
if [ "$code" = 1 ] && grep -F 'fvm-floor: true needs fvm: true' "$work/err" > /dev/null && [ ! -s "$work/out" ]; then
  ok "fvm false with fvm-floor true is refused, and nothing is written"
else bad "fvm false with fvm-floor true is refused" "exit $code: $(cat "$work/err")"; fi
for row in '{"make":"t","fvm":false}' '{"make":"t","fvm-floor":true}' '{"make":"t","fvm":true,"fvm-floor":true}'; do
  run "$row" ""
  if [ "$code" = 0 ]; then ok "$row passes"; else bad "$row passes" "$(cat "$work/err")"; fi
done

# fvm is true or false: any other word installs no SDK yet writes the DART line.
for word in '"no"' '"0"' '"False"' '""'; do
  run "{\"make\":\"t\",\"fvm\":$word}" ""
  if [ "$code" = 2 ] && grep -F 'fvm is true or false' "$work/err" > /dev/null && [ ! -s "$work/out" ]; then
    ok "fvm $word is refused with exit 2"
  else bad "fvm $word is refused" "exit $code: $(cat "$work/err")"; fi
done

# A virtual_mac gets the keys of its machine from the table of places.
places="$work/places.json"
printf '{"machines":{"mac-26":{"keys":{"macos-vm":"arm64","macos-vm-system":"26"}},"mac-15-intel":{"keys":{"macos-vm":"x64"}}}}\n' > "$places"
run '{"make":"t","virtual_mac":"mac-26","label":"macos-26"}' '' PLACES_FILE="$places"
[ "$code" = 0 ] && ok "a row with a virtual_mac passes" || bad "a row with a virtual_mac passes" "$(cat "$work/err")"
expect "a virtual_mac sets the machine's processor" macos-vm arm64
expect "a virtual_mac sets the machine's system" macos-vm-system 26
expect "a virtual_mac is read itself, for the check of the system" virtual_mac mac-26
expect "the label is read" label macos-26
run '{"make":"t","virtual_mac":"mac-15-intel"}' '' PLACES_FILE="$places"
expect "the x64 machine sets the x64 key alone" macos-vm x64
expect "and no system" macos-vm-system ""
run '{"make":"t","virtual_mac":""}' '' PLACES_FILE="$places"
[ "$code" = 0 ] && ok "an empty virtual_mac is the row on its own label" || bad "an empty virtual_mac is the row on its own label" "$(cat "$work/err")"
expect "which keeps no machine key" macos-vm ""
run '{"make":"t","virtual_mac":"mac-99"}' '' PLACES_FILE="$places"
if [ "$code" = 1 ] && grep -qF "virtual_mac names 'mac-99', a machine that $places does not list" "$work/err"; then ok "a machine the table does not list is refused by name"
else bad "a machine the table does not list is refused by name" "exit $code: $(cat "$work/err")"; fi
run '{"make":"t","virtual_mac":"mac-26"}' '' PLACES_FILE="$work/none.json"
if [ "$code" = 1 ] && grep -qF "the table of places $work/none.json is missing" "$work/err"; then ok "a missing table is refused"
else bad "a missing table is refused" "exit $code: $(cat "$work/err")"; fi
# The table in the tree beside the keys file is the one that is read.
run '{"make":"t","virtual_mac":"mac-27","label":"xcode-27"}' ''
expect "with no PLACES_FILE the table beside the keys file is read" macos-vm-system 27

echo "resolve_row_test: all cases pass"