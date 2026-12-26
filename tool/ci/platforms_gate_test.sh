#!/usr/bin/env bash
# Tests: tool/platforms_gate.sh
# Proves the platform gate offline: a DART stub answers pana's activation and
# run, records the pubspec the snapshot holds and prints the tags a case names
# (no network, no pana). Cases: every claimed platform inferred; a claimed
# platform not inferred is named; no platforms: block refused before pana runs;
# the snapshot loses the platforms: block while the working tree keeps it; a
# path override becomes an absolute path in the snapshot; an override with no
# dependency is refused; the overrides of pubspec_overrides.yaml, which pana sets
# aside, replace the pubspec's own; a pana that never ends ends at its limit; the flutter
# plugin's platforms: block stays. Run by `make check`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
src="$(dirname "$here")"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

command -v jq >/dev/null 2>&1 || fail "jq is needed: the gate parses pana's output with it"

# The gate sits in a folder of its own, as it does when a package runs it from
# .ci-tool/<ref>/. The package is another folder, and every case runs the gate
# from the package root.
tool="$dir/ci/tool"
pkg="$dir/pkg"
mkdir -p "$tool/ci" "$pkg" "$dir/stubbin"
cp "$src/platforms_gate.sh" "$src/pins.sh" "$tool/"
cp "$src/ci/wait_lib.sh" "$tool/ci/"

# The stub: activation succeeds; the run records the snapshot's pubspec, sleeps
# when STUB_HANG is set, and prints the tags of STUB_TAGS.
cat > "$dir/stubbin/dart" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  "pub global activate pana "*) exit 0 ;;
  "pub global run pana --json .")
    cp pubspec.yaml "$SEEN"
    if [ -n "${STUB_HANG:-}" ]; then sleep 30; fi
    tags=""
    for t in ${STUB_TAGS:-}; do tags="${tags:+$tags,}\"$t\""; done
    printf '{"tags":[%s],"runtimeInfo":{"panaVersion":"0.0.0"},"report":{"sections":[{"id":"platform","title":"Platform","summary":"pana: the platforms the code supports"}]}}\n' "$tags"
    ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$dir/stubbin/dart"

ALL="platform:android platform:ios platform:linux platform:macos platform:web platform:windows"
CLAIM_ALL=$'platforms:\n  android:\n  ios:\n  linux:\n  macos:\n  web:\n  windows:\n'
FLUTTER=$'flutter:\n  plugin:\n    platforms:\n      android:\n        package: fixture\n'
CLAIM="$CLAIM_ALL"
BODY=""

# write_pubspec: the fixture pubspec from CLAIM, FLUTTER and BODY.
write_pubspec() {
  printf 'name: fixture\nversion: 1.0.0\n%s%s%s' "$CLAIM" "$FLUTTER" "$BODY" > "$pkg/pubspec.yaml"
}

# run_gate <case> <tags>: runs the gate in the fixture. Sets $status and writes
# $dir/<case>.out, $dir/calls and $dir/seen.yaml. $limit and $hang are read
# when set; the caller clears them after a case that sets them.
run_gate() {
  : > "$dir/calls"
  rm -f "$dir/seen.yaml"
  set +e
  (cd "$pkg" && CALLS="$dir/calls" SEEN="$dir/seen.yaml" STUB_TAGS="$2" STUB_HANG="${hang:-}" \
    DART="$dir/stubbin/dart" PANA_VERSION=0.0.0-test PLATFORMS_PANA_LIMIT="${limit:-}" \
    bash "$tool/platforms_gate.sh" > "$dir/$1.out" 2>&1)
  status=$?
  set -e
}

# a. every claimed platform is inferred: exit 0 and the OK line
write_pubspec
run_gate a "$ALL"
[ "$status" = 0 ] || fail "(a) exit $status: $(cat "$dir/a.out")"
grep -q "^platforms_gate: OK (pana 0.0.0) — every claimed platform is inferred from the code (android ios linux macos web windows)$" "$dir/a.out" \
  || fail "(a) no OK line: $(cat "$dir/a.out")"
ok "(a) all six claimed platforms inferred: exit 0, the OK line"

# b. web claimed, not inferred: exit 1 naming web
run_gate b "platform:android platform:ios platform:linux platform:macos platform:windows"
[ "$status" = 1 ] || fail "(b) exit $status, want 1: $(cat "$dir/b.out")"
grep -q "supports: web$" "$dir/b.out" || fail "(b) the FAIL line does not name web: $(cat "$dir/b.out")"
ok "(b) web claimed but not inferred: exit 1, the FAIL line names web"

# c. no platforms: block: exit 1 before pana is ever called
CLAIM=""
write_pubspec
run_gate c "$ALL"
[ "$status" = 1 ] || fail "(c) exit $status, want 1"
grep -q "declares no platforms:" "$dir/c.out" || fail "(c) no declare-platforms line: $(cat "$dir/c.out")"
[ ! -s "$dir/calls" ] || fail "(c) pana was called: $(cat "$dir/calls")"
CLAIM="$CLAIM_ALL"
ok "(c) no platforms: block: exit 1 with the declare line, pana never called"

# d. the snapshot pana sees has no platforms: block; the working tree keeps it
write_pubspec
cp "$pkg/pubspec.yaml" "$dir/tree-before.yaml"
run_gate d "$ALL"
[ "$status" = 0 ] || fail "(d) exit $status: $(cat "$dir/d.out")"
if grep -q "^platforms:" "$dir/seen.yaml"; then fail "(d) the snapshot keeps the platforms: block"; fi
cmp -s "$dir/tree-before.yaml" "$pkg/pubspec.yaml" || fail "(d) the working tree's pubspec changed"
grep -q "^platforms:" "$pkg/pubspec.yaml" || fail "(d) the working tree lost its platforms: block"
ok "(d) the snapshot has no platforms: block; the working tree's pubspec is unchanged"

# e. a path override becomes an absolute path on the same-named dependency
BODY=$'dependencies:\n  foo: ^1.0.0\ndependency_overrides:\n  foo:\n    path: ../foo\n'
write_pubspec
run_gate e "$ALL"
[ "$status" = 0 ] || fail "(e) exit $status: $(cat "$dir/e.out")"
grep -qx "  foo:" "$dir/seen.yaml" || fail "(e) the snapshot has no foo: entry"
grep -q "^    path: /.*/foo$" "$dir/seen.yaml" || fail "(e) foo is not a path to an absolute foo: $(cat "$dir/seen.yaml")"
if grep -q "^  foo: \^1.0.0" "$dir/seen.yaml"; then fail "(e) foo kept its hosted constraint"; fi
BODY=""
ok "(e) the path override is absolute on the same-named dependency in the snapshot"

# f. a path override with no matching dependency: exit 1 naming it
BODY=$'dependencies:\n  foo: ^1.0.0\ndependency_overrides:\n  bar:\n    path: ../bar\n'
write_pubspec
run_gate f "$ALL"
[ "$status" = 1 ] || fail "(f) exit $status, want 1"
grep -q "dependency_overrides path 'bar' has no matching dependency" "$dir/f.out" \
  || fail "(f) the refusal does not name bar: $(cat "$dir/f.out")"
if grep -q "pub global run" "$dir/calls"; then fail "(f) pana ran"; fi
BODY=""
ok "(f) an override with no dependency: exit 1 naming it, pana never run"

# k. pana sets pubspec_overrides.yaml aside, so its path override is written into
# the snapshot's pubspec. The section replaces the pubspec's own, as pub reads it,
# and an override of a package this one does not name is no fault.
BODY=$'dependencies:\n  foo: ^1.0.0\n  baz: ^2.0.0\ndependency_overrides:\n  baz:\n    path: ../baz\n'
write_pubspec
printf 'dependency_overrides:\n  # not on pub.dev yet\n  foo:\n    path: ../foo\n  transitive:\n    path: ../transitive\n' > "$pkg/pubspec_overrides.yaml"
run_gate k "$ALL"
[ "$status" = 0 ] || fail "(k) exit $status: $(cat "$dir/k.out")"
sed -n '/^dependencies:/,/^dependency_overrides:/p' "$dir/seen.yaml" > "$dir/seen-deps.yaml"
grep -q "^    path: /.*/foo$" "$dir/seen-deps.yaml" || fail "(k) foo is not a path to an absolute foo: $(cat "$dir/seen.yaml")"
grep -qx "  baz: ^2.0.0" "$dir/seen-deps.yaml" || fail "(k) the pubspec's own override of baz was used beside the file's section: $(cat "$dir/seen.yaml")"
if grep -q "transitive" "$dir/seen.yaml"; then fail "(k) an override of no dependency reached the snapshot"; fi
ok "(k) a path override of pubspec_overrides.yaml reaches the snapshot, in place of the pubspec's own section"

# l. a pubspec_overrides.yaml with no such section leaves the pubspec's own in use
printf 'workspace:\n' > "$pkg/pubspec_overrides.yaml"
run_gate l "$ALL"
rm "$pkg/pubspec_overrides.yaml"
[ "$status" = 0 ] || fail "(l) exit $status: $(cat "$dir/l.out")"
sed -n '/^dependencies:/,/^dependency_overrides:/p' "$dir/seen.yaml" > "$dir/seen-deps.yaml"
grep -q "^    path: /.*/baz$" "$dir/seen-deps.yaml" || fail "(l) the pubspec's own override was dropped: $(cat "$dir/seen.yaml")"
BODY=""
ok "(l) a pubspec_overrides.yaml with no dependency_overrides leaves the pubspec's section in use"

# g. a pana that never ends ends at its limit with the named failure
hang=1
limit=1
write_pubspec
run_gate g "$ALL"
hang=""
limit=""
[ "$status" = 1 ] || fail "(g) exit $status, want 1: $(cat "$dir/g.out")"
grep -q "pana did not finish in 1 seconds" "$dir/g.out" || fail "(g) no named limit failure: $(cat "$dir/g.out")"
ok "(g) a pana that never ends: exit 1 at the limit with the named failure"

# h. the flutter plugin's platforms: block is kept in the snapshot
write_pubspec
run_gate h "$ALL"
[ "$status" = 0 ] || fail "(h) exit $status: $(cat "$dir/h.out")"
grep -qx "  plugin:" "$dir/seen.yaml" || fail "(h) the snapshot lost flutter: plugin:"
grep -qx "    platforms:" "$dir/seen.yaml" || fail "(h) the snapshot lost flutter: plugin: platforms:"
ok "(h) the flutter plugin's platforms: block stays in the snapshot"

# i. with no PANA_VERSION, the pin is the package's own tool/versions.env, read from
# the package root; PLATFORMS_PINS names another file and wins over it
printf 'PANA_VERSION="9.9.9"\n' > "$dir/package.env"
mkdir -p "$pkg/tool"
cp "$dir/package.env" "$pkg/tool/versions.env"
printf 'PANA_VERSION="8.8.8"\n' > "$dir/other.env"
write_pubspec
pin_run() { # pin_run <case> [VAR=value…]: runs the gate without PANA_VERSION
  local name="$1"
  shift
  : > "$dir/calls"
  (cd "$pkg" && env -u PANA_VERSION CALLS="$dir/calls" SEEN="$dir/seen.yaml" STUB_TAGS="$ALL" \
    DART="$dir/stubbin/dart" ${@+"$@"} bash "$tool/platforms_gate.sh" > "$dir/$name.out" 2>&1) || true
}
pin_run i
grep -qx "pub global activate pana 9.9.9" "$dir/calls" \
  || fail "(i) the package's pin was not read: calls were '$(cat "$dir/calls")': $(cat "$dir/i.out")"
pin_run j PLATFORMS_PINS="$dir/other.env"
grep -qx "pub global activate pana 8.8.8" "$dir/calls" \
  || fail "(j) PLATFORMS_PINS was not read: calls were '$(cat "$dir/calls")': $(cat "$dir/j.out")"
ok "(i, j) the pin comes from the package root's tool/versions.env; PLATFORMS_PINS names another file"

echo "platforms_gate_test: all cases pass"
