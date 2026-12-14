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

# The level and its tag are the capability's results, so a row's make target
# names the phone it booted; the tag is still printed, which emulator.sh reads.
: > "$dir/result"
[ "$(RESULT_FILE="$dir/result" bash "$here/image_tag.sh" 37.0 google_apis)" = google_apis ] ||
  fail "stdout: the chosen tag is not printed"
[ "$(cat "$dir/result")" = "$(printf 'level=37.0\ntag=google_apis')" ] ||
  fail "result lines: $(cat "$dir/result")"
ok "the level and its tag are written as results, with the tag on stdout as well"

# Today's keys. The template of the SDK key in action.yml, with the tag from
# image_tag.sh, is the text the template had with aosp_atd written in.
old='${{ runner.os }}-${{ runner.arch }}-api${{ inputs.api-level }}-aosp_atd-x86_64-img${{ steps.img.outputs.runner-image }}'
new='${{ runner.os }}-${{ runner.arch }}-api${{ inputs.api-level }}-${{ steps.tag.outputs.tag }}-x86_64-img${{ steps.img.outputs.runner-image }}'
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

# The image of a row that names a tag is part of the AVD key too (the revision
# number alone does not tell two tags apart); no tag adds nothing.
img_part="\${{ inputs.image && format('-{0}', inputs.image) || '' }}"
avd='${{ runner.os }}-${{ runner.arch }}-${{ inputs.api-level }}-emu${{ steps.emu-ver.outputs.version }}-img${{ steps.emu-ver.outputs.image }}'"$img_part"'-settled-swiftshader-ram2048'
[ "$(grep -cF -- "key: $avd" "$here/action.yml")" = 2 ] || fail "action.yml: the ghcr AVD key changed"
[ "$(grep -cF -- "key: avd-$avd" "$here/action.yml")" = 2 ] || fail "action.yml: the gha AVD key changed"
grep -Fx 'RAM=2048M' "$here/emulator.sh" >/dev/null || fail "emulator.sh: the phone's memory is not the one the AVD keys name (ram2048)"
ok "the AVD keys carry no tag and name the phone's memory"

# Every line of levels.txt is a level, a tag image_tag.sh may print, a class
# the table types (base) or blank (the support tool computes it), and a why,
# in four tab-separated fields, with no level twice.
seen=" "
count=0
while IFS=$'\t' read -r l t c why extra; do
  case "$l" in '' | '#'*) continue ;; esac
  [ -z "$extra" ] || fail "levels.txt: more than four fields for $l"
  case "$l" in [0-9][0-9] | [0-9][0-9].[0-9]) ;; *) fail "levels.txt: not a level: $l" ;; esac
  case "$t" in aosp_atd | default) ;; *) fail "levels.txt: unknown tag for $l: $t" ;; esac
  case "$c" in '' | base) ;; *) fail "levels.txt: a class the table types is base or blank, not $c, for $l" ;; esac
  [ "$c" != base ] || [ -n "$why" ] || fail "levels.txt: $l is typed base with no why; a typed class states its reason"
  case "$seen" in *" $l "*) fail "levels.txt: $l is listed twice" ;; esac
  seen="$seen$l "
  want "$l" "$t"
  count=$((count + 1))
done < "$here/levels.txt"
[ "$count" = 17 ] || fail "levels.txt has $count levels, expected 17"
ok "every line of levels.txt has a known tag and a known or blank class, and image_tag.sh gives its tag"

# A tag named by a row: the level's own tag and every tag of images.txt are
# printed; an empty second argument is none; a tag the level lacks, and a level
# the table lacks, are errors that name what exists.
for l in 21 24 26 28 29 30 34 36 37.0; do
  [ "$(bash "$here/image_tag.sh" "$l" google_apis)" = google_apis ] || fail "API $l: google_apis was not accepted"
done
[ "$(bash "$here/image_tag.sh" 30 aosp_atd)" = aosp_atd ] || fail "API 30: the level's own tag was not accepted"
[ "$(bash "$here/image_tag.sh" 29 default)" = default ] || fail "API 29: the level's own tag was not accepted"
[ "$(bash "$here/image_tag.sh" 34 '')" = aosp_atd ] || fail "API 34: an empty tag did not give the rule's tag"
ok "a row's tag is accepted for the levels whose tables list it, an empty tag is the rule"

got=0
bash "$here/image_tag.sh" 27 google_apis > "$dir/out" 2> "$dir/err" || got=$?
[ "$got" = 1 ] || fail "API 27 google_apis: exit $got, expected 1"
[ ! -s "$dir/out" ] || fail "API 27 google_apis: something was printed on stdout"
grep -F "::error::android-emulator: no x86_64 system image tagged google_apis for API level 27; the tags that level has: default" "$dir/err" >/dev/null \
  || { cat "$dir/err" >&2; fail "API 27 google_apis: the error does not name the tags"; }
bash "$here/image_tag.sh" 30 google_atd > "$dir/out" 2> "$dir/err" && fail "API 30 google_atd was accepted"
grep -F "the tags that level has: aosp_atd google_apis" "$dir/err" >/dev/null || { cat "$dir/err" >&2; fail "API 30 google_atd: the error does not name the tags"; }
bash "$here/image_tag.sh" 38 google_apis > "$dir/out" 2> "$dir/err" && fail "API 38 google_apis was accepted"
grep -F "no x86_64 system image for API level 38; the levels that have one:" "$dir/err" >/dev/null || { cat "$dir/err" >&2; fail "API 38: the error does not name the levels"; }
ok "a tag a level lacks is an error that names the level's tags; a level the table lacks is named as before"

# Every line of images.txt is a level of levels.txt with a tag that is not that
# level's own, in two tab-separated fields, with no pair twice.
seen=" "
count=0
while IFS=$'\t' read -r l t extra; do
  case "$l" in '' | '#'*) continue ;; esac
  [ -z "$extra" ] || fail "images.txt: more than two fields for $l"
  case "$t" in google_apis) ;; *) fail "images.txt: unknown tag for $l: $t" ;; esac
  [ "$t" != "$(tag "$l")" ] || fail "images.txt: $l $t is the level's own tag"
  case "$seen" in *" $l/$t "*) fail "images.txt: $l $t is listed twice" ;; esac
  seen="$seen$l/$t "
  [ "$(bash "$here/image_tag.sh" "$l" "$t")" = "$t" ] || fail "images.txt: image_tag.sh does not give $l $t"
  count=$((count + 1))
done < "$here/images.txt"
[ "$count" = 16 ] || fail "images.txt has $count lines, expected 16"
ok "every line of images.txt is a level of levels.txt with a further tag, and image_tag.sh gives it"

echo "image_tag_test: all cases pass"
