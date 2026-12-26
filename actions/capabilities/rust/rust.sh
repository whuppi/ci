#!/usr/bin/env bash
# The rust capability's shell steps, one function per phase.
#
# action.yml calls `rust.sh <phase>` once per step, passes the step's values by
# environment variables and sets RESULT_FILE to GITHUB_OUTPUT, where the
# result lines this script writes go. The script never writes GITHUB_ENV or
# GITHUB_PATH. The rust-cache, actions/cache and registry-cache steps stay in
# action.yml, since they are other actions.
#
# Phases, in the order the action runs them:
#   revisions                vendored revisions and the lists the caches are keyed on
#   toolchain                install the pinned Rust toolchain
#   target-dir               one cargo target dir for every build path
#   target-key               the key, fallback and paths of the ghcr-target archive
#   drop-path-packages       drop every path package a fallback restore brought
#   drop-fingerprints        drop fingerprints whose library is gone or empty
#   restored-artifacts       log what the restores brought back
#   pin-mtimes               pin vendor source mtimes for cargo freshness
#   cache-hit                the result of the restore that ran
#   cargo-env                the cargo settings for the run, as a file of exports
#
# Result: when RESULT_FILE names a file, a phase that has outputs appends them
# there, in the format of GITHUB_OUTPUT (name=value, or name<<DELIMITER, the
# lines, DELIMITER), through write_result:
#   revisions    engine-rev, revs, workspaces, paths
#   target-key   key, fallback, paths
#   cache-hit    cache-hit
#   cargo-env    env-file
#
# Overrides for the offline test (rust_test.sh): none beyond the environment each
# phase reads, and the `git`, `rustup`, `rustc`, `cargo` and `jq` programs found
# on PATH, which the test replaces with stubs.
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
    echo "::error::rust: cache is on and neither cache-key nor engine-key is set; an empty family would share one archive between unrelated rows" >&2
    exit 1
  fi
  # A literal ~ in the paths: the cache actions expand it, never this shell.
  tilde='~'
  revs=""
  engine_rev=""
  workspaces=""
  target_paths=""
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
    workspaces="$workspaces$p -> target"$'\n'
    target_paths="$target_paths$p/target"$'\n'
  done <<< "$INPUTS_VENDOR_PATHS"
  [ -n "$engine_rev" ] || { echo "::error::rust: vendor-paths is empty" >&2; exit 1; }
  write_result engine-rev "$engine_rev"
  write_result revs "$revs"
  write_result workspaces "${workspaces%$'\n'}"
  write_result paths "${target_paths}$tilde/.cargo/registry/index
$tilde/.cargo/registry/cache
$tilde/.cargo/git/db"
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
# + features = same artifact, reused; and rust-cache persists that
# one tree.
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

# ghcr-target mode: the whole tree, restored before the mtime pin (the pin
# must run AFTER every restore, or the restored dep-info would be older than
# the sources it describes).
#
# The family is engine-key when set, else cache-key. A row whose
# target tree differs from the others' MUST NOT share their family:
# rust-cache saves once per key from whichever job finishes first, and a
# near-empty tree finishes before a compile row, so the compile row's
# dependency tree was never saved and every "warm" run rebuilt all of it.
# One family per compile target, whole target dir, on ghcr: nothing can
# shadow it.
# FAMILY REVS PATHS HASHES RUNNER_OS RUNNER_ARCH
phase_target_key() {
  write_result key "$FAMILY-$RUNNER_OS-$RUNNER_ARCH-$REVS-$HASHES"
  write_result fallback "$FAMILY-$RUNNER_OS-$RUNNER_ARCH-latest"
  write_result paths "$PATHS"
}

# The fallback key restores the target of ANOTHER vendored revision (the
# family's latest). Its registry crates are still right, but every
# PATH package (one whose sources live in this checkout: the engines and
# tools of the workspace) was built from other sources, and the mtime
# pin makes cargo accept it anyway: the row would run the old build
# as the new one. A hand-kept list of names once missed a build tool, so a
# stale binary ran with flags it did not know. So the set is cargo's own,
# never a list: every member of the vendored workspaces plus every
# package cargo resolves with no source (`source == null`, a path
# package) from each workspace root. Their fingerprints are dropped and
# cargo rebuilds them under the pin; registry crates are reused. A
# package whose name a registry crate shares is dropped too, which costs a
# rebuild and never a stale build. If cargo cannot list them, the job
# fails: an empty list here would mean a stale build, never a clean one.
# INPUTS_VENDOR_PATHS INPUTS_VENDOR_ROOT
phase_drop_path_packages() {
  set -u
  engine=$(sed -n 1p <<< "$INPUTS_VENDOR_PATHS")
  # Every path package the engine's build resolves (it builds the other
  # vendored crates as path dependencies, and has the lock)...
  names=$(cargo metadata --format-version 1 --locked --manifest-path "$engine/Cargo.toml" \
    | jq -r '.packages[]|select(.source==null)|.name') \
    || { echo "::error::rust: cargo metadata failed for $engine" >&2; exit 1; }
  # ...and every member of each vendored workspace, each built on its own
  # for its tests (an optional path dependency is not always resolved).
  while IFS= read -r ws; do
    [ -n "$ws" ] || continue
    members=$(cargo metadata --no-deps --format-version 1 --manifest-path "$ws/Cargo.toml" | jq -r '.packages[].name') \
      || { echo "::error::rust: cargo metadata --no-deps failed in $ws" >&2; exit 1; }
    [ -n "$members" ] || { echo "::error::rust: cargo metadata listed no package in $ws" >&2; exit 1; }
    names=$(printf '%s\n%s\n' "$names" "$members")
  done <<< "$INPUTS_VENDOR_PATHS"
  dropped=0
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    while IFS= read -r dir; do
      rm -rf "${dir:?}"
      dropped=$((dropped + 1))
    done < <(find "$INPUTS_VENDOR_ROOT" -path '*/target/*' -path '*/.fingerprint/*' -type d -name "$name-*" -prune)
  done < <(printf '%s\n' "$names" | sort -u)
  echo "fallback restore: $dropped fingerprints of path packages dropped ($(printf '%s\n' "$names" | sort -u | grep -c .) packages); they rebuild"
}

# A restored tree can hold a library unit's fingerprint whose library
# is gone or empty: an archive saved after a partial prune, or by a run
# that failed mid-write (failed runs save too, so the fix-up push is
# warm). Cargo trusts the fingerprint, and rustc then fails a dependent
# with "can't find crate". So drop every library fingerprint whose
# `deps/lib<name>-<hash>.*` files are missing or any of them empty;
# cargo rebuilds those units.
# INPUTS_VENDOR_ROOT
phase_drop_fingerprints() {
  dropped=0
  while IFS= read -r fp; do
    unit_dir=$(dirname "$fp")
    profile=$(dirname "$(dirname "$unit_dir")")
    broken=true
    for lib in "$profile"/deps/lib*-"${unit_dir##*-}".*; do
      [ -s "$lib" ] || { broken=true; break; }
      broken=false
    done
    if $broken; then
      rm -rf "${unit_dir:?}"
      dropped=$((dropped + 1))
    fi
  done < <(find "$INPUTS_VENDOR_ROOT" -path '*/target/*' -path '*/.fingerprint/*' -type f -name 'lib-*' ! -name '*.json')
  echo "library fingerprints dropped for a missing or empty library: $dropped"
}

# What the restores actually brought back, per target triple: the
# engine outputs and their fingerprints. When a warm row still
# compiles, this line says whether the cache was missing something or
# cargo rejected what was there.
# INPUTS_VENDOR_PATHS INPUTS_ENGINE_GLOB
phase_restored_artifacts() {
  engine=$(sed -n 1p <<< "$INPUTS_VENDOR_PATHS")
  for t in "$engine"/target/*/ "$engine"/target/*/*/; do
    [ -d "$t/deps" ] || continue  # passes: a target folder that holds no build
    so=$(find "$t/deps" -maxdepth 1 \( -name "lib${INPUTS_ENGINE_GLOB}.so" -o -name "lib${INPUTS_ENGINE_GLOB}.dylib" -o -name "${INPUTS_ENGINE_GLOB}.dll" -o -name "lib${INPUTS_ENGINE_GLOB}.a" -o -name "${INPUTS_ENGINE_GLOB}.wasm" \) 2>/dev/null | wc -l | tr -d ' ')
    rl=$(find "$t/deps" -maxdepth 1 -name "lib${INPUTS_ENGINE_GLOB}*.rlib" 2>/dev/null | wc -l | tr -d ' ')
    fp=$(find "$t/.fingerprint" -maxdepth 1 -name "${INPUTS_ENGINE_GLOB}-*" 2>/dev/null | wc -l | tr -d ' ')
    echo "  ${t#"$engine"/target/}: engine outputs=$so rlibs=$rl fingerprints=$fp"
  done
}

# cargo fingerprints a PATH crate (the vendored engine, unlike a
# registry crate, which is fingerprinted by content) by its sources'
# mtimes, two ways, and both must agree between the run that saved the
# cache and the run that restores it:
#   1. every source must be OLDER than the cached dep-info, and
#   2. the package fingerprint records "the newest file's mtime AND its
#      path" and compares that string for equality
#      (PrecalculatedComponentsChanged in cargo's fingerprint log).
# A checkout stamps every file "now", so (1) fails on every run and the
# engine recompiles while the cache only serves dependencies. Pinning
# all of the vendor root to one past instant fixes (1) but breaks (2):
# with every mtime equal, which file counts as "newest" is decided by
# directory-walk order, which differs between runner VMs. So after the
# pin, each package's Cargo.toml is bumped one day later: one file,
# deterministically the newest, and both runs record the same string.
#
# This is ONLY correct because the cache key names the exact vendored
# revisions: same key means byte-identical sources, so reusing the
# artifact is right; any source change means a new revision, a new key
# and a cold build. It was measured, not assumed: with the pin in place
# cargo does NOT notice an edited source file (its mtime is older than
# the cached dep-info), so the revisions in the key are the ONLY thing
# standing between this step and a stale binary. Remove them and it
# serves one. The ghcr mode's fallback key is the one restore that
# brings another revision's target; the drop-path-packages phase runs
# before this pin. Never widen the touch to anything outside the vendor
# root, and never run it on a developer machine: local builds rely on
# real mtimes.
# INPUTS_VENDOR_ROOT
phase_pin_mtimes() {
  find "$INPUTS_VENDOR_ROOT" -type f -not -path '*/target/*' -exec touch -t 200001010000 {} +
  find "$INPUTS_VENDOR_ROOT" -name Cargo.toml -not -path '*/target/*' -exec touch -t 200001020000 {} +
  echo "vendor mtimes pinned (Cargo.toml newest)"
}

# The cargo settings for CI, as a file of export lines that actions/row-run
# sources before the make target (nothing here writes GITHUB_ENV, so
# every line is a literal). They are written last, after every step above,
# so none of them enters a cache key.
# RUNNER_TEMP
phase_cargo_env() {
  {
    # Incremental artifacts are useless on a fresh runner, bloat the
    # cache, and rust-cache strips them anyway. Keep this 0 in CI.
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

# The result of the restore that ran, so the make target sees what the cache
# brought and its check can say so. action.yml names the value: the ghcr
# archive's hit in ghcr-target mode, the engine archive's otherwise, empty when
# no cache ran, which writes no result.
# INPUTS_CACHE_HIT
phase_cache_hit() {
  [ -n "${INPUTS_CACHE_HIT:-}" ] || return 0  # passes: no cache step ran, so there is no hit to report
  write_result cache-hit "$INPUTS_CACHE_HIT"
}

case "${1:-}" in
  revisions)          phase_revisions ;;
  toolchain)          phase_toolchain ;;
  target-dir)         phase_target_dir ;;
  target-key)         phase_target_key ;;
  drop-path-packages) phase_drop_path_packages ;;
  drop-fingerprints)  phase_drop_fingerprints ;;
  restored-artifacts) phase_restored_artifacts ;;
  pin-mtimes)         phase_pin_mtimes ;;
  cache-hit)          phase_cache_hit ;;
  cargo-env)          phase_cargo_env ;;
  *)
    echo "usage: rust.sh revisions|toolchain|target-dir|target-key|drop-path-packages|drop-fingerprints|restored-artifacts|pin-mtimes|cache-hit|cargo-env" >&2
    exit 2 ;;
esac
