#!/usr/bin/env bash
# Proves image_tag.sh: the tag for the first and last level of each list, the
# levels between, and the error for a level with no image; and pins the cache
# keys of today's rows: every level that has had the aosp_atd image keeps the
# same key text, the AVD keys carry no tag, and the default level is one of them.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

tag() { bash "$here/image_tag.sh" "$1"; }
want() { # want <level> <tag>
  [ "$(tag "$1")" = "$2" ] || fail "API $1: expected $2, got $(tag "$1")"
}

# aosp_atd where Google lists one (30 to 37.0), the default image below 30.
for l in 30 31 32 33 34 35 36 37.0; do want "$l" aosp_atd; done
for l in 21 22 23 24 25 26 27 28 29; do want "$l" default; done
ok "aosp_atd for 30 to 37.0, default for 21 to 29"

# A level with no image: exit 1, and the error names the levels that have one.
for l in 20 38 37 37.1 abc 30.0; do
  got=0
  bash "$here/image_tag.sh" "$l" > "$dir/out" 2> "$dir/err" || got=$?
  [ "$got" = 1 ] || fail "API $l: exit $got, expected 1"
  [ ! -s "$dir/out" ] || fail "API $l: something was printed on stdout"
  grep -F "::error::android-emulator: no x86_64 system image for API level $l; the levels that have one: 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37.0" "$dir/err" >/dev/null \
    || { cat "$dir/err" >&2; fail "API $l: the error does not name the levels"; }
done
ok "a level with no image is an error that names the levels with one"

got=0
bash "$here/image_tag.sh" > /dev/null 2>&1 || got=$?
[ "$got" = 2 ] || fail "no argument: exit $got, expected 2"
ok "no argument exits 2"

# Today's keys. The template of the SDK key in action.yml, with the tag from
# image_tag.sh, is the text the template had with aosp_atd written in.
old='${{ runner.os }}-${{ runner.arch }}-api${{ inputs.api-level }}-aosp_atd-x86_64-img${{ steps.img.outputs.version }}'
new='${{ runner.os }}-${{ runner.arch }}-api${{ inputs.api-level }}-${{ steps.tag.outputs.tag }}-x86_64-img${{ steps.img.outputs.version }}'
[ "$(grep -cF -- "key: $new" "$here/action.yml")" = 2 ] || fail "action.yml: the SDK key template is not on exactly its two lines (restore and save)"
grep -F "key: $old" "$here/action.yml" >/dev/null && fail "action.yml: an SDK key still has aosp_atd written in"
default_level="$(sed -n "/^  api-level:/,/^  avd-cache:/p" "$here/action.yml" | sed -n "s/^    default: '\(.*\)'$/\1/p")"
[ "$default_level" = 30 ] || fail "the default API level is '$default_level', not 30"
for l in "$default_level" 30 34 36; do
  t="$(tag "$l")"
  got="${new//\$\{\{ steps.tag.outputs.tag \}\}/$t}"
  was="$old"
  got="${got//\$\{\{ inputs.api-level \}\}/$l}"
  was="${was//\$\{\{ inputs.api-level \}\}/$l}"
  [ "$got" = "$was" ] || fail "API $l: the SDK key text changed: $got vs $was"
done
ok "the SDK key of API 30 (the default level), 34 and 36 is the text it was with aosp_atd written in"

avd='${{ runner.os }}-${{ runner.arch }}-${{ inputs.api-level }}-emu${{ steps.emu-ver.outputs.version }}-img${{ steps.emu-ver.outputs.image }}-settled-swiftshader-ram4096'
[ "$(grep -cF -- "key: $avd" "$here/action.yml")" = 2 ] || fail "action.yml: the ghcr AVD key changed"
[ "$(grep -cF -- "key: avd-$avd" "$here/action.yml")" = 2 ] || fail "action.yml: the gha AVD key changed"
grep -F 'RAM="${ANDROID_EMULATOR_RAM:-4096M}"' "$here/emulator.sh" >/dev/null || fail "emulator.sh: the phone's memory is not the one the AVD keys name (ram4096)"
ok "the AVD keys carry no tag and name the phone's memory"

# The android-emulator job of self-check.yml has one row for every level of
# the table, no more and no fewer.
workflow="$here/../../../.github/workflows/self-check.yml"
listed="$(sed -n "s/^          - { api: '\\([0-9.]*\\)', expect: .*$/\\1/p" "$workflow" | tr '\n' ' ' | sed 's/ $//')"
table="$(sed -n 's/^default_levels="\(.*\)"$/\1/p' "$here/image_tag.sh")"
[ -n "$listed" ] || fail "self-check.yml: the rows of the android-emulator job were not found"
[ "$listed" = "$table" ] || fail "self-check.yml boots [$listed], image_tag.sh accepts [$table]"
ok "self-check.yml has a row for exactly the levels the table accepts"

echo "image_tag_test: all cases pass"
