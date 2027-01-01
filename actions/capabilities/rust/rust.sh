#!/usr/bin/env bash
# The rust capability's shell steps, one function per phase.
#
# action.yml calls `rust.sh <phase>` once per step, passes the step's values by
# environment variables and sets RESULT_FILE to GITHUB_OUTPUT, where the
# result lines this script writes go. The script never writes GITHUB_ENV or
# GITHUB_PATH. The registry-cache step stays in action.yml, since it is another
# action.
#
# Phases, in the order the action runs them:
#   revisions    vendored revisions
#   toolchain    install the pinned Rust toolchain
#   target-dir   one cargo target dir for every build path
#   crates       the slot, key and paths of the outside crates' archive
#   cache-hit    the result of the restore, when one ran
#   cargo-env    the cargo settings for the run, as a file of exports
#
# Result: when RESULT_FILE names a file, a phase that has outputs appends them
# there, in the format of GITHUB_OUTPUT (name=value, or name<<DELIMITER, the
# lines, DELIMITER), through write_result:
#   revisions    engine-rev, revs
#   target-dir   target-dir-file
#   crates       slot, key, paths
#   cache-hit    cache-hit
#   cargo-env    env-file
#
# Overrides for the offline test (rust_test.sh): none beyond the environment each
# phase reads, and the `git`, `rustup` and `rustc` programs found on PATH, which
# the test replaces with stubs.
#
# Each phase reads the variables its step set; the header of its function names
# them.
#
# Usage: rust.sh <phase>
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

# One path per line, whichever whitespace separated them: a row carries the list
# as words.
if [ -n "${INPUTS_VENDOR_PATHS:-}" ]; then
  INPUTS_VENDOR_PATHS="$(list_words "$INPUTS_VENDOR_PATHS")"
fi

# INPUTS_VENDOR_PATHS INPUTS_CACHE FAMILY
phase_revisions() {
  set -u
  if [ "$INPUTS_CACHE" = true ] && [ -z "$FAMILY" ]; then
    echo "::error::rust: cache is on and cache-key is not set; an empty family would share one archive between unrelated rows" >&2
    exit 1
  fi
  revs=""
  engine_rev=""
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in
      /*|*..*|*[!A-Za-z0-9._/-]*)
        echo "::error::rust: vendor path '$p' must be relative, with letters, digits and ._/- only" >&2
        exit 1 ;;
    esac
    rev=$(git rev-parse "HEAD:$p") || { echo "::error::rust: git has no revision for vendor path '$p'" >&2; exit 1; }
    [ -n "$engine_rev" ] || engine_rev="$rev"
    revs="${revs:+$revs-}$rev"
  done <<< "$INPUTS_VENDOR_PATHS"
  [ -n "$engine_rev" ] || { echo "::error::rust: vendor-paths is empty" >&2; exit 1; }
  write_result engine-rev "$engine_rev"
  write_result revs "$revs"
}

# Drives the runner's pre-installed rustup directly. Do not swap in
# dtolnay/rust-toolchain: it ships no version tags, so it can only be
# pinned to a rolling master SHA.
# INPUTS_TARGETS
phase_toolchain() {
  # RUST_VERSION is the single pin in tool/versions.env: install
  # exactly it (a rolling `stable` would make CI non-reproducible and
  # never test the engine's declared floor).
  source tool/versions.env
  rustup toolchain install "$RUST_VERSION" --profile minimal --no-self-update
  rustup default "$RUST_VERSION"
  # targets input is comma- or space-separated; empty means no extra targets
  for t in $(tr ',' ' ' <<< "$INPUTS_TARGETS"); do
    rustup target add "$t"
  done
  rustc --version
}

# ONE cargo target dir for every build path in the job: the repository
# hook (a build inside Gradle or Xcode), a release cross-compiler script
# and `cargo test` all land in the engine's target/. Same triple + profile
# + features = same artifact, built once in the row.
#
# The hook cannot take this from an env var: its runner strips the
# environment to a fixed allowlist before spawning it. HOME survives, so
# the override is a file under it, named by the target-dir-file input.
# INPUTS_TARGET_DIR_FILE INPUTS_VENDOR_PATHS GITHUB_WORKSPACE HOME
phase_target_dir() {
  set -u
  case "$INPUTS_TARGET_DIR_FILE" in
    /*|*..*|*[!A-Za-z0-9._/-]*)
      echo "::error::rust: target-dir-file '$INPUTS_TARGET_DIR_FILE' must be relative to HOME, with letters, digits and ._/- only" >&2
      exit 1 ;;
  esac
  engine=$(sed -n 1p <<< "$INPUTS_VENDOR_PATHS")
  mkdir -p "$(dirname "$HOME/$INPUTS_TARGET_DIR_FILE")"
  printf '%s\n' "$GITHUB_WORKSPACE/$engine/target" > "$HOME/$INPUTS_TARGET_DIR_FILE"
  write_result target-dir-file "$INPUTS_TARGET_DIR_FILE"
  echo "cargo target dir: $GITHUB_WORKSPACE/$engine/target"
}

# The archive of the outside crates, as cargo downloads them: the index, the
# crate files and the git databases. Never a target folder: compiled code of ours
# would then be reused, and only a build from the checkout proves the checkout.
# The key names every lock file under the vendor paths and the Rust pin. It
# decides when a new archive is saved, never what a row builds: cargo reads the
# lock files itself and downloads what an older archive lacks.
# INPUTS_VENDOR_PATHS FAMILY RUNNER_OS RUNNER_ARCH
phase_crates() {
  set -u
  source tool/versions.env
  local p lock locks=""
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    while IFS= read -r lock; do
      [ -n "$lock" ] || continue
      locks="$locks$lock $(git hash-object "$lock")"$'\n'
    done <<< "$(find "$p" -name Cargo.lock -not -path '*/target/*' | LC_ALL=C sort)"
  done <<< "$INPUTS_VENDOR_PATHS"
  # A literal ~ in the paths: registry-cache expands it, never this shell.
  local tilde='~'
  write_result slot "crates-$FAMILY-$(runner_system)"
  write_result key "rust-$RUST_VERSION-$(printf '%s' "$locks" | git hash-object --stdin)"
  write_result paths "$tilde/.cargo/registry/index
$tilde/.cargo/registry/cache
$tilde/.cargo/git/db"
}

# The cargo settings for CI, as a file of export lines that actions/row-run
# sources before the make target (nothing here writes GITHUB_ENV, so
# every line is a literal).
# RUNNER_TEMP
phase_cargo_env() {
  {
    # Incremental artifacts are useless on a fresh runner. Keep this 0 in CI.
    echo "export CARGO_INCREMENTAL=0"
    # crates.io fetches occasionally drop mid-transfer on CI (curl 56,
    # connection reset). cargo's default is 3 retries; 10 rides out a
    # short registry blip instead of failing the whole build.
    echo "export CARGO_NET_RETRY=10"
    # HTTP/2 multiplexing intermittently fails crates.io with a framing
    # layer error (curl 16) that the retry above doesn't catch; HTTP/1.1
    # avoids that class.
    echo "export CARGO_HTTP_MULTIPLEXING=false"
  } > "$RUNNER_TEMP/cargo-env.sh"
  write_result env-file "$RUNNER_TEMP/cargo-env.sh"
}

# The result of the restore, so the make target sees what the cache brought and
# its check can say so. Empty when nothing was restored, which writes no result.
# INPUTS_CACHE_HIT
phase_cache_hit() {
  [ -n "${INPUTS_CACHE_HIT:-}" ] || return 0  # passes: nothing was restored, so there is no hit to report
  write_result cache-hit "$INPUTS_CACHE_HIT"
}

case "${1:-}" in
  revisions)  phase_revisions ;;
  toolchain)  phase_toolchain ;;
  target-dir) phase_target_dir ;;
  crates)     phase_crates ;;
  cache-hit)  phase_cache_hit ;;
  cargo-env)  phase_cargo_env ;;
  *)
    echo "usage: rust.sh revisions|toolchain|target-dir|crates|cache-hit|cargo-env" >&2
    exit 2 ;;
esac
