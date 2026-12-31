#!/usr/bin/env bash
# The artifact-cache capability's two shell steps, one function per phase.
#
# action.yml calls `artifact_cache.sh <phase>` once per step and passes the step's
# values by environment variables. The cache steps stay in action.yml, since
# they are another action.
#
#   key    validates the name and the make words, reads the revision of every
#          key path from git and writes the cache key
#   build  runs the make targets unless every ready file exists, and then
#          refuses a ready file they did not write
#
# Result: when RESULT_FILE names a file, each phase that has one writes its line
# there at the end:
#   key    key=<name>-<RUNNER_OS>-<RUNNER_ARCH>[-<revision of each key path>]-<hash of the key files>-<hash of the recipe>
#          The recipe is the make words, the cache paths and the ready files: an
#          archive holds what they name, so a changed list never meets an older archive.
#   build  cache-hit=<what the restore answered>, when it answered anything
#
# Overrides for the offline test (artifact_cache_test.sh): none beyond the environment
# each phase reads, and the `git` and `make` programs found on PATH, which the
# test replaces with a stub for make.
#
# A row carries each list as words, and a workflow input may carry it as lines:
# every list splits at any whitespace.
#
# Usage: artifact_cache.sh lists|key|build
#   lists INPUTS_PATHS INPUTS_KEY_FILES      one per line, for actions/cache and hashFiles
#   key   INPUTS_NAME INPUTS_KEY_PATHS INPUTS_MAKE INPUTS_PATHS INPUTS_READY_FILES FILES_HASH RUNNER_OS RUNNER_ARCH
#   build INPUTS_READY_FILES INPUTS_MAKE INPUTS_CACHE_HIT
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

phase_key() {
  set -u
  case "$INPUTS_NAME" in
    ''|*[!A-Za-z0-9._-]*)
      echo "::error::artifact-cache: name '$INPUTS_NAME' must be letters, digits and ._- only" >&2
      exit 1 ;;
  esac
  # A make word that starts with a dash would be an option for make.
  for w in $INPUTS_MAKE; do
    case "$w" in
      -*|*[!A-Za-z0-9._/-]*)
        echo "::error::artifact-cache: make word '$w' must be a target name, with letters, digits and ._/- only" >&2
        exit 1 ;;
    esac
  done
  revs=""
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in
      /*|*..*|*[!A-Za-z0-9._/-]*)
        echo "::error::artifact-cache: key path '$p' must be relative, with letters, digits and ._/- only" >&2
        exit 1 ;;
    esac
    rev=$(git rev-parse "HEAD:$p") || { echo "::error::artifact-cache: git has no revision for key path '$p'" >&2; exit 1; }
    revs="$revs-$rev"
  done <<< "$(list_words "$INPUTS_KEY_PATHS")"
  local recipe list
  recipe="$(for list in "$INPUTS_MAKE" "$INPUTS_PATHS" "$INPUTS_READY_FILES"; do printf '%s\n--\n' "$(list_words "$list")"; done | git hash-object --stdin)"
  write_result key "$INPUTS_NAME-$RUNNER_OS-$RUNNER_ARCH$revs-$FILES_HASH-${recipe:0:12}"
}

# The lists that actions/cache and hashFiles read take one entry per line only.
# INPUTS_PATHS INPUTS_KEY_FILES
phase_lists() {
  write_result paths "$(list_words "$INPUTS_PATHS")"
  write_result key-files "$(list_words "$INPUTS_KEY_FILES")"
}

# first_missing: the first ready file that does not exist, or nothing.
first_missing() {
  local f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -f "$f" ] || { echo "$f"; return 0; }  # passes: the caller reads the name
  done <<< "$(list_words "$INPUTS_READY_FILES")"
}

# The build gate trusts a ready file by its mere existence, which is only safe
# because the key names every input that shapes the file. The result of the
# restore is written before anything builds, so the row's make target sees it.
# INPUTS_READY_FILES INPUTS_MAKE INPUTS_CACHE_HIT
phase_build() {
  if [ -n "${INPUTS_CACHE_HIT:-}" ]; then
    write_result cache-hit "$INPUTS_CACHE_HIT"
  fi
  local missing
  missing="$(first_missing)"
  if [ -z "$missing" ]; then
    echo "artifact-cache artifact present: skipping the build"
  else
    read -r -a targets <<< "$(list_words "$INPUTS_MAKE" | tr '\n' ' ')"
    make "${targets[@]}"
    missing="$(first_missing)"
    if [ -n "$missing" ]; then
      echo "::error::artifact-cache: make ${targets[*]} ended and $missing does not exist; ready-files names what those targets write" >&2
      exit 1
    fi
  fi
}

case "${1:-}" in
  lists) phase_lists ;;
  key)   phase_key ;;
  build) phase_build ;;
  *)
    echo "usage: artifact_cache.sh lists|key|build" >&2
    exit 2 ;;
esac
