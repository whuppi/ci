#!/usr/bin/env bash
# Checks that the machine has the pinned Rust toolchain, the cargo settings and
# one target folder, and that the engine builds into it.
#
# The check of the rust capability: `make check-rust` runs it, in the root of a
# package after the capability set the machine up (a row of the model whose
# package carries the vendored crate, or the rust-artifact-cache job of
# self-check.yml). It fails unless:
#   - rustc is the RUST_VERSION that tool/versions.env pins;
#   - git resolves a revision for the engine folder, and it is RUST_ENGINE_REV
#     when that is set;
#   - the cargo settings hold CARGO_INCREMENTAL=0: the lines of RUST_ENV_FILE
#     when that is set, else the environment, which is what a make target sees
#     after actions/row-run sourced the file;
#   - the file of RUST_TARGET_DIR_FILE, when that is set, names the engine's
#     target folder as an absolute path under the package;
#   - `cargo build` of the engine, run with the settings, leaves an artifact
#     whose name holds RUST_ENGINE_GLOB, when that is set.
# It fails with `::error::rust: <what was wanted and what was found>`.
#
# Env: RUST_VENDOR_PATH       the engine's folder, relative to the package
#                             (default vendor/engine)
#      RUST_ENGINE_GLOB       part of the name of the engine's artifacts
#      RUST_ENGINE_REV        the capability's engine-rev output
#      RUST_ENV_FILE          the capability's env-file output
#      RUST_TARGET_DIR_FILE   the capability's target-dir-file input
#      RUST_PINS              the pins file (default tool/versions.env)
#
# Usage: RUST_VENDOR_PATH=<folder> check_rust.sh
set -euo pipefail

die() {
  echo "::error::rust: $*" >&2
  exit 1
}

vendor="${RUST_VENDOR_PATH:-vendor/engine}"
pins="${RUST_PINS:-tool/versions.env}"
[ -f "$pins" ] || die "no pins file $pins; run from the package's root"
# shellcheck source=/dev/null
source "$pins"
[ -n "${RUST_VERSION:-}" ] || die "$pins does not set RUST_VERSION"

rustc_version="$(rustc --version | cut -d' ' -f2)" || die "'rustc --version' failed"
echo "rustc $rustc_version"
[ "$rustc_version" = "$RUST_VERSION" ] || die "rustc is not the pinned $RUST_VERSION: $rustc_version"

rev="$(git rev-parse "HEAD:$vendor" 2> /dev/null)" || die "git has no revision for $vendor"
if [ -n "${RUST_ENGINE_REV:-}" ] && [ "$rev" != "$RUST_ENGINE_REV" ]; then
  die "the engine revision is $rev, the capability reported $RUST_ENGINE_REV"
fi

env_file="${RUST_ENV_FILE:-}"
if [ -n "$env_file" ]; then
  [ -f "$env_file" ] || die "the settings file $env_file does not exist"
  grep -x 'export CARGO_INCREMENTAL=0' "$env_file" > /dev/null || die "$env_file has no 'export CARGO_INCREMENTAL=0'"
else
  [ "${CARGO_INCREMENTAL:-}" = 0 ] || die "CARGO_INCREMENTAL is '${CARGO_INCREMENTAL:-}' in the environment, wanted 0"
fi

if [ -n "${RUST_TARGET_DIR_FILE:-}" ]; then
  want="$(pwd)/$vendor/target"
  got="$(cat "$HOME/$RUST_TARGET_DIR_FILE" 2> /dev/null)" || die "no target folder file at $HOME/$RUST_TARGET_DIR_FILE"
  [ "$got" = "$want" ] || die "the target folder file holds $got, wanted $want"
fi

# The build runs with the settings file read first, as actions/row-run does.
(
  if [ -n "$env_file" ]; then
    # shellcheck source=/dev/null
    source "$env_file"
  fi
  cargo build --manifest-path "$vendor/Cargo.toml"
) || die "cargo build of $vendor failed"

if [ -n "${RUST_ENGINE_GLOB:-}" ]; then
  built="$(find "$vendor/target" -name "*${RUST_ENGINE_GLOB}*" 2> /dev/null)"
  [ -n "$built" ] || die "the build left no artifact named *${RUST_ENGINE_GLOB}* under $vendor/target"
fi
echo "rust: toolchain, revision, settings, target folder and build are right"
