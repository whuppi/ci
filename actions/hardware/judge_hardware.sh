#!/usr/bin/env bash
# Holds the runner's processor, before anything is fetched, against two things:
#
#   - what the machine it boots needs (`musts` of tool/support_matrix/data/places.json), so
#     a host that cannot run it is red here and not after its system of 77 GB. The machine
#     is the row's virtual_mac; for a row that boots one by its own macos-vm key, every
#     machine that key boots.
#   - what the row asks (`hardware`, words such as `maker=intel speed=slow has=avx2`, as
#     the support tool writes them). An ask that is not met is red. What the row wishes for
#     (`hardware_prefer`) is said and never makes it red.
#
# A row that is drawn (ROW_DRAWS set) may give its runner back instead: a draw before the
# last that meets neither the machine's musts nor the row's ask writes gave-back=true and
# ends, and the next draw takes the row. The wishes are wanted of the first draw alone.
# The last draw runs what came, and is red when a must is not met, naming every processor
# the draws found.
#
# `has` words are the kernel's flag words, or a level of the table (x86-64-v3, x86-64-v4).
# `speed` is judged by the table of the place that measured the row: the machine's, or
# the place of a row key (`pace_by_key`). A processor ci did not measure there meets no
# speed.
#
# Input by environment:
#   ROW_VIRTUAL_MAC      the machine of the table that runs the row, or empty
#   ROW_MACOS_VM         the row's macos-vm key (x64 or arm64), or empty
#   ROW_HARDWARE         the row key hardware, or empty
#   ROW_HARDWARE_PREFER  the row key hardware_prefer, or empty
#   ROW_X86SIM           the row key x86sim, true for a row on the simulator
#   ROW_DRAW, ROW_DRAWS  the row keys draw and draws, empty for a row that is not drawn
#   ROW_FOUND            the row key found: the processors the draws before this one found
# Output: gave-back (true or false) and found, as key=value lines in RESULT_FILE.
# Overrides for the offline test (judge_hardware_test.sh): PLACES_FILE, MACHINE_PROC
# (default /proc), and stubs of uname and sysctl on PATH.
#
# Usage: judge_hardware.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
places="${PLACES_FILE:-$here/../../tool/support_matrix/data/places.json}"
proc="${MACHINE_PROC:-/proc}"
machine="${ROW_VIRTUAL_MAC:-}"
arch="${ROW_MACOS_VM:-}"
asks="${ROW_HARDWARE:-}"
wishes="${ROW_HARDWARE_PREFER:-}"
draw="${ROW_DRAW:-0}" draws="${ROW_DRAWS:-0}"
result="${RESULT_FILE:-/dev/null}"

die() { echo "::error::hardware: $*" >&2; exit 1; }

system="$(uname -s)"
musts=""
needs_machine=false
[ "$system" != Linux ] || [ -z "$machine$arch" ] || needs_machine=true
# A drawn row always asks something; with nothing here its ask was lost, and a
# green end would stand for a row that never ran.
[ "$draws" = 0 ] || [ -n "$asks$wishes" ] || die "draw $draw of $draws asks nothing of the processor: the row's hardware did not reach this step"
[ "$needs_machine" = true ] || [ -n "$asks$wishes" ] || exit 0  # passes: nothing is asked of this runner
[ -f "$places" ] || die "the table of places $places is missing"
if [ "$needs_machine" = true ]; then
  musts="$(jq -r --arg m "$machine" --arg a "$arch" '
    [ .machines | to_entries[]
      | select(if $m != "" then .key == $m else .value.keys["macos-vm"] == $a end)
      | .value.musts.has // [] | .[] ] | unique | join(",")' "$places")"
fi
[ -n "$musts$asks$wishes" ] || exit 0  # passes: the machine asks nothing of the processor

# The processor: its name, maker and flags, as the system reports them.
if [ "$system" = Darwin ]; then
  model="$(sysctl -n machdep.cpu.brand_string 2> /dev/null || true)"
  vendor="$(sysctl -n machdep.cpu.vendor 2> /dev/null || true)"
  flags="$( (sysctl -n machdep.cpu.features machdep.cpu.leaf7_features 2> /dev/null || true) | tr 'A-Z\n' 'a-z ')"
else
  model="$(sed -n 's/^model name[[:space:]]*: *//p' "$proc/cpuinfo" 2> /dev/null | sed -n 1p)"
  vendor="$(sed -n 's/^vendor_id[[:space:]]*: *//p' "$proc/cpuinfo" 2> /dev/null | sed -n 1p)"
  flags="$(sed -n 's/^flags[[:space:]]*: *//p' "$proc/cpuinfo" 2> /dev/null | sed -n 1p)"
fi
case "$vendor" in
  GenuineIntel) maker=intel ;;
  AuthenticAMD) maker=amd ;;
  *) maker="" ;;
esac
here_is="${model:-a processor that gives no name}"

# flagged <word>: the processor has the flag, or every flag of the level and those under it.
flagged() {
  local words
  words="$(jq -r --arg w "$1" '
    if .levels[$w] then [ .levels | to_entries[] | .key ] as $order
      | [ .levels | to_entries[] | select(.key as $k | ($order | index($k)) <= ($order | index($w))) | .value[] ] | join(" ")
    else $w end' "$places")"
  local flag
  for flag in $words; do
    case " $flags " in *" $flag "*) ;; *) return 1 ;; esac
  done
}

# speed_is <fast|slow>: by the place that measured this row.
speed_is() {
  local place=""
  if [ -n "$machine" ]; then
    place="$(jq -r --arg m "$machine" '.machines[$m].pace // empty' "$places")"
  elif [ "${ROW_X86SIM:-false}" = true ]; then
    place="$(jq -r '.pace_by_key.x86sim // empty' "$places")"
  fi
  [ -n "$place" ] || return 1
  [ "$(jq -r --arg p "$place" --arg n "$model" --arg want "$1" '
    .pace.slow_from as $from
    | [ .processors | to_entries[] | select(.value.match as $m | $n | contains($m)) | .key ][0] as $name
    | (.pace[$p][$name // ""].parts // null) as $parts
    | if $parts == null then "no"
      elif $want == "slow" then (if [ $parts[] | . >= $from ] | all then "yes" else "no" end)
      else (if [ $parts[] | . < $from ] | all then "yes" else "no" end) end' "$places")" = yes ]
}

# modelled <text>: the processor's name, or the table's name for it, holds the text.
modelled() {
  local text="${1//_/ }"
  case "$model" in *"$text"*) return 0 ;; esac  # passes: the processor's own name holds the text
  [ "$(jq -r --arg n "$model" --arg t "$text" '
    [ .processors | to_entries[] | select(.value.match as $m | $n | contains($m)) | select(.key | contains($t)) ] | length > 0' "$places")" = true ]
}

# meets <words>: every trait of the words holds. `maker` is one of, `model` one of
# (`|`), `has` all, `lacks` none.
meets() {
  local word trait value one found
  for word in $1; do
    trait="${word%%=*}" value="${word#*=}"
    case "$trait" in
      maker)
        case ",$value," in *",$maker,"*) [ -n "$maker" ] || return 1 ;; *) return 1 ;; esac ;;
      speed) speed_is "$value" || return 1 ;;
      has)
        for one in ${value//,/ }; do flagged "$one" || return 1; done ;;
      lacks)
        for one in ${value//,/ }; do ! flagged "$one" || return 1; done ;;
      model)
        found=false
        IFS='|' read -r -a texts <<< "$value"
        for one in "${texts[@]}"; do ! modelled "$one" || found=true; done
        [ "$found" = true ] || return 1 ;;
      *) die "'$word' is no trait of hardware" ;;
    esac
  done
}

found="${ROW_FOUND:-}${ROW_FOUND:+, }$here_is"
[ "$draws" = 0 ] || echo "found=$found" >> "$result"

# A draw before the last gives its runner back for one it does not fit.
if [ "$draw" -lt "$draws" ]; then
  unfit=""
  { [ -z "$musts" ] || meets "has=$musts"; } || unfit="the machine needs has=$musts"
  [ -n "$unfit" ] || [ -z "$asks" ] || meets "$asks" || unfit="the row asks $asks"
  [ -n "$unfit" ] || [ "$draw" != 1 ] || [ -z "$wishes" ] || meets "$wishes" || unfit="the row wishes $wishes"
  if [ -n "$unfit" ]; then
    echo "gave-back=true" >> "$result"
    echo "::notice::hardware: $unfit: not met by $here_is. Gave the runner back; draw $((draw + 1)) of $draws takes the row"
    [ -z "${GITHUB_STEP_SUMMARY:-}" ] ||
      echo "Draw $draw of $draws gave back $here_is: $unfit." >> "$GITHUB_STEP_SUMMARY"
    exit 0  # passes: the row is the next draw's
  fi
fi
[ "$draws" = 0 ] || echo "gave-back=false" >> "$result"
[ "$draws" = 0 ] || [ -z "${GITHUB_STEP_SUMMARY:-}" ] ||
  echo "Draw $draw of $draws runs the row on $here_is. Found: $found." >> "$GITHUB_STEP_SUMMARY"
if [ -n "$musts" ]; then
  if meets "has=$musts"; then
    echo "hardware: the machine ${machine:-macos-vm $arch} needs has=$musts: met"
  else
    die "the machine ${machine:-macos-vm $arch} needs has=$musts: not met; this runner is $here_is"
  fi
fi
if [ -n "$asks" ]; then
  if meets "$asks"; then
    echo "hardware: the row asks $asks: met"
  else
    if [ "$draws" = 0 ]; then
      die "the row asks $asks: not met; this runner is $here_is. Run this job again for another runner"
    fi
    die "the row asks $asks; $draws draws found $found. Run this job again for another draw"
  fi
fi
if [ -n "$wishes" ]; then
  if meets "$wishes"; then
    echo "hardware: the row wishes $wishes: met"
  else
    echo "hardware: the row wishes $wishes: not met; it runs here, since a wish makes no row red"
  fi
fi
