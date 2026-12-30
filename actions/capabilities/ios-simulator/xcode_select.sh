# shellcheck shell=bash
# The Xcode an iOS runtime is installed and booted with.
#
# select_xcode <runtime> <min_sdk> prints the DEVELOPER_DIR of the installed
# Xcode whose iOS Simulator SDK covers the runtime: the Xcode with the lowest
# simulator SDK at least <min_sdk>, and among Xcodes with that SDK the newest
# Xcode. It reads the Xcode folders the image carries (Xcode*.app under
# IOS_SIMULATOR_XCODE_ROOT, default /Applications), asking each one
# `xcodebuild -showsdks` and `xcodebuild -version` once, so no path or SDK table
# is typed here. The table of Xcode -> simulator SDK and version is built on
# the first selection and kept in IOS_SIMULATOR_XCODE_TABLE when that names a
# file (boot_runtimes.sh sets one per walk, and its install script shares it);
# a later selection reads the table without asking the Xcodes again. When none
# fits it prints an error naming the runtime and every Xcode it found with its
# simulator SDK, and returns 1.
#
# IOS_SIMULATOR_XCODE_ROOT is for the offline test: the folder of Xcode*.app.
# IOS_SIMULATOR_XCODE_TABLE is the file holding the Xcode table for a walk.
build_xcode_table() {
  local root app dev real label sdk xver seen
  root="${IOS_SIMULATOR_XCODE_ROOT-/Applications}"
  seen=$'\n'
  printf '# dev\tlabel\tsdk\tversion\n'
  for app in "$root"/Xcode_*.app "$root"/Xcode.app; do
    dev="$app/Contents/Developer"
    [ -d "$dev" ] || continue  # passes: a pattern that matched no Xcode
    real="$(cd "$dev" && pwd -P)"
    case "$seen" in
      *$'\n'"$real"$'\n'*) continue ;;
    esac
    seen="$seen$real"$'\n'
    label="$(basename "$app")"
    # A bounded call: an Xcode that never answers is named, never waited on.
    sdk="$(DEVELOPER_DIR="$dev" bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcodebuild -showsdks 2>/dev/null |
      awk '
        function cmp(a, b, i, na, nb, x, y) {
          na = split(a, A, "."); nb = split(b, B, ".")
          for (i = 1; i <= 3; i++) {
            x = (i <= na ? A[i] : 0) + 0
            y = (i <= nb ? B[i] : 0) + 0
            if (x > y) return 1
            if (x < y) return -1
          }
          return 0
        }
        match($0, /iphonesimulator[0-9][0-9.]*/) {
          v = substr($0, RSTART + 15, RLENGTH - 15)
          sub(/[.]$/, "", v)
          if (max == "" || cmp(v, max) > 0) max = v
        }
        END { if (max != "") print max }' || true)"
    if [ -z "$sdk" ]; then
      printf '%s\t%s\t-\t-\n' "$dev" "$label"
      continue
    fi
    xver="$(DEVELOPER_DIR="$dev" bounded_out "$IOS_SIMULATOR_COMMAND_LIMIT" xcodebuild -version 2>/dev/null |
      sed -n 's/^Xcode \([0-9][0-9.]*\).*/\1/p' | awk 'NR == 1 { print }' || true)"
    [ -n "$xver" ] || xver=0
    printf '%s\t%s\t%s\t%s\n' "$dev" "$label" "$sdk" "$xver"
  done
}

# xcode_rows: prints the table, from IOS_SIMULATOR_XCODE_TABLE when that names a file,
# which the first call writes; without one the Xcodes are asked each time.
xcode_rows() {
  local table="${IOS_SIMULATOR_XCODE_TABLE:-}"
  if [ -z "$table" ]; then
    build_xcode_table
  else
    if [ ! -s "$table" ]; then
      build_xcode_table > "$table.tmp" && mv "$table.tmp" "$table"
    fi
    cat "$table"
  fi
}

# xcodes_newest_first: prints the DEVELOPER_DIR and the folder's name, tab separated, of
# every Xcode of the table that has an iOS Simulator SDK, the newest Xcode first.
xcodes_newest_first() {
  xcode_rows | awk -F'\t' '$1 !~ /^#/ && NF >= 4 && $3 != "-" {
    split($4, V, "."); printf "%06d%06d%06d\t%s\t%s\n", V[1], V[2], V[3], $1, $2 }' | sort -r | cut -f2-
}

select_xcode() {
  local runtime="$1" min_sdk="${2:-}" root rows dev label sdk xver cmp pick
  local found="" best="" best_sdk="" best_xver=""
  [ -n "$min_sdk" ] || min_sdk="$runtime"
  root="${IOS_SIMULATOR_XCODE_ROOT-/Applications}"
  rows="$(xcode_rows)" || return 1
  while IFS=$'\t' read -r dev label sdk xver; do
    case "$dev" in
      '' | '#'*) continue ;;
    esac
    if [ "$sdk" = - ]; then
      found="${found}${found:+, }$label (no iOS Simulator SDK)"
      continue
    fi
    found="${found}${found:+, }$label (iphonesimulator$sdk)"
    if [ "$(version_cmp "$sdk" "$min_sdk")" = -1 ]; then continue; fi
    pick=0
    if [ -z "$best" ]; then
      pick=1
    else
      cmp="$(version_cmp "$sdk" "$best_sdk")"
      if [ "$cmp" = -1 ]; then
        pick=1
      elif [ "$cmp" = 0 ]; then
        if [ "$(version_cmp "$xver" "$best_xver")" = 1 ]; then pick=1; fi
      fi
    fi
    if [ "$pick" = 1 ]; then
      best="$dev"
      best_sdk="$sdk"
      best_xver="$xver"
    fi
  done <<< "$rows"
  if [ -z "$best" ]; then
    echo "::error::ios-simulator: no installed Xcode covers runtime $runtime with an iOS Simulator SDK of $min_sdk or newer; Xcodes found under $root: ${found:-none}" >&2
    return 1
  fi
  printf '%s\n' "$best"
}

# version_cmp <a> <b>: prints -1, 0 or 1 as dotted version <a> is below, equal
# to or above <b>; parts missing from a shorter version count as 0.
version_cmp() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    na = split(a, A, "."); nb = split(b, B, ".")
    for (i = 1; i <= 3; i++) {
      x = (i <= na ? A[i] : 0) + 0
      y = (i <= nb ? B[i] : 0) + 0
      if (x > y) { print 1; exit }
      if (x < y) { print -1; exit }
    }
    print 0
  }'
}
