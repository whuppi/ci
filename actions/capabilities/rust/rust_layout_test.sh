#!/usr/bin/env bash
# Tests: actions/capabilities/rust/rust.sh actions/capabilities/rust/action.yml
# What the capability reads and keeps of a target folder, against the folder a
# real cargo writes. Cargo changes that layout between releases (1.100 moved
# every unit into build/<package>/<hash>/), and a phase that looks in the old
# place finds nothing and says nothing, so each one is checked by what happens
# next: what a build compiles, what the built program prints.
#
# The workspace is shaped like a vendored engine: a library of the three crate
# types whose files carry no hash, and a tool that uses it.
#
# Env: RUST_LAYOUT_TOOLCHAINS, rustup toolchain names separated by spaces, to
# run every case under each; unset, the cargo on PATH.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
rust="$here/rust.sh"
action="$here/action.yml"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

command -v cargo >/dev/null 2>&1 || fail "cargo is required: the layout is cargo's own"
command -v yq >/dev/null 2>&1 || fail "yq is required to read the action"

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
unset CARGO_TARGET_DIR

root="$work/repo"
engine="$root/vendor/engine"
target="$engine/target"

write_workspace() {
  mkdir -p "$engine/core/src" "$engine/tool/src"
  printf '[workspace]\nmembers = ["core", "tool"]\nresolver = "2"\n' > "$engine/Cargo.toml"
  printf '[package]\nname = "engine_core"\nversion = "0.1.0"\nedition = "2021"\n\n[lib]\ncrate-type = ["cdylib", "rlib", "staticlib"]\n' > "$engine/core/Cargo.toml"
  printf '[package]\nname = "engine_tool"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\nengine_core = { path = "../core" }\n' > "$engine/tool/Cargo.toml"
  version v1
  tool_source ""
}
version() { printf 'pub fn v() -> &'\''static str { "%s" }\n' "$1" > "$engine/core/src/lib.rs"; }
tool_source() { printf 'fn main() { println!("{}", engine_core::v()); }\n%s\n' "$1" > "$engine/tool/src/main.rs"; }

build() { (cd "$engine" && cargo build -q --offline) > "$work/build.log" 2>&1; }
run_tool() { (cd "$engine" && cargo run -q --offline -p engine_tool 2> "$work/build.log"); }
phase() {
  (cd "$root" && env INPUTS_VENDOR_PATHS=vendor/engine INPUTS_VENDOR_ROOT=vendor INPUTS_ENGINE_GLOB=engine_core \
    bash "$rust" "$1") > "$work/phase.log" 2>&1 || fail "$label: rust.sh $1: $(cat "$work/phase.log")"
}
save() { rm -rf "${work:?}/saved"; cp -Rp "$target" "$work/saved"; }
restore() { rm -rf "${target:?}"; cp -Rp "$work/saved" "$target"; }
library_files() { find "$target" -type f \( -name 'libengine_core*.rlib' -o -name 'libengine_core*.a' -o -name 'libengine_core*.so' -o -name 'libengine_core*.dylib' \) \( -path '*/deps/*' -o -path '*/out/*' \); }
fingerprints() { find "$target" -type f -name 'lib-engine_core'; }

# The paths the action archives of the engine, as find patterns. `**/` is any
# number of folders, none included, and find's * crosses folders.
archived_patterns() {
  yq -r '.runs.steps[] | select(.name == "Engine cache paths and key") | .env.PATHS_VALUE' "$action" \
    | sed -e 's/\${{ inputs.vendor-root }}/vendor/g' -e 's/\${{ inputs.engine-glob }}/engine_core/g' -e 's|\*\*/|*|g' -e '/^$/d'
}
archived() {  # file, relative to the root
  local pattern
  while IFS= read -r pattern; do
    [ -z "$(find "$root/$1" \( -path "$root/$pattern" -o -path "$root/$pattern/*" \))" ] || return 0
  done <<< "$(archived_patterns)"
  return 1
}

cases() {
  rm -rf "${root:?}"
  write_workspace

  # A restore of another revision: without the drop, the old build is served.
  phase pin-mtimes
  build || fail "$label: the first build: $(cat "$work/build.log")"
  save
  version v2
  restore
  phase pin-mtimes
  [ "$(run_tool)" = v1 ] || fail "$label: the stale build was not served, so this case proves nothing"
  restore
  phase drop-path-packages
  phase pin-mtimes
  [ "$(run_tool)" = v2 ] || fail "$label: a restored tree served the old build after drop-path-packages ($(cat "$work/phase.log"))"
  ok "$label: drop-path-packages: the changed library is built again"

  # An intact tree keeps every fingerprint: nothing is compiled twice.
  build || fail "$label: $(cat "$work/build.log")"
  phase drop-fingerprints
  grep -qF 'missing or empty library: 0' "$work/phase.log" \
    || fail "$label: drop-fingerprints dropped a unit of an intact tree: $(cat "$work/phase.log")"
  ok "$label: drop-fingerprints: an intact tree keeps its units, unhashed library names included"

  # A library that is gone or empty: cargo would trust its fingerprint.
  local damage file
  for damage in empty gone; do
    build || fail "$label: $(cat "$work/build.log")"
    while IFS= read -r file; do
      if [ "$damage" = empty ]; then : > "$file"; else rm -f "$file"; fi
    done <<< "$(library_files)"
    tool_source "// $damage"
    phase drop-fingerprints
    build || fail "$label: a library that is $damage was trusted after drop-fingerprints ($(cat "$work/phase.log")): $(cat "$work/build.log")"
    ok "$label: drop-fingerprints: a library that is $damage is built again"
  done

  phase restored-artifacts
  grep -Eq '^  debug/: engine outputs=[1-9][0-9]* rlibs=[1-9][0-9]* fingerprints=[1-9]' "$work/phase.log" \
    || fail "$label: restored-artifacts does not count the engine: '$(cat "$work/phase.log")'"
  ok "$label: restored-artifacts: the engine's outputs and fingerprints are counted"

  # The engine archive holds the unit's libraries and its fingerprint.
  local missing="" seen=0
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    seen=$((seen + 1))
    archived "${file#"$root"/}" || missing="$missing ${file#"$target"/}"
  done <<< "$(library_files; fingerprints)"
  [ "$seen" -gt 0 ] || fail "$label: no library and no fingerprint of the engine was found"
  [ -z "$missing" ] || fail "$label: the engine archive leaves out:$missing"
  ok "$label: action.yml: the engine archive holds the libraries and the fingerprint"
}

if [ -z "${RUST_LAYOUT_TOOLCHAINS:-}" ]; then
  label="$(cargo --version | cut -d' ' -f1,2)"
  cases
else
  read -r -a toolchains <<< "$RUST_LAYOUT_TOOLCHAINS"
  for toolchain in "${toolchains[@]}"; do
    export RUSTUP_TOOLCHAIN="$toolchain"
    label="cargo $toolchain"
    cases
  done
fi

echo "rust_layout_test: all cases pass"
