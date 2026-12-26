#!/usr/bin/env bash
# shellcheck shell=bash
# ────────────────────────────────────────────────────────────────────
# platforms_gate.sh — the ONE pub.dev platform-support gate.
#
# A package runs it through tool/ci_tool.sh at the release its workflows pin
# (docs/ARCHITECTURE.md). Edit it here, in whuppi/ci: a package holds no copy of it.
#
# The package claims its platforms in the top-level `platforms:` block of its
# pubspec.yaml. pana trusts a declared block, so the gate runs pana on a
# snapshot of the working tree WITHOUT that block: pana then infers the
# platforms from the code, and the gate fails naming every claimed platform the
# code does not support. The working tree is never changed.
#
# PANA_VERSION tracks pub.dev's LATEST via each repo's upgrade job, so the
# gate runs the same pana pub.dev runs — otherwise it drifts from the verdict
# it exists to predict. pana needs a recent STABLE sdk: a pre-release dart
# can't satisfy pana's floor, so `activate` fails loudly rather than silently
# resolving an OLDER pana (a false green that hides the regression).
#
# Env (REQUIRED, no fallback — the caller passes them; a missing one fails
# loud, never guesses):
#   DART                 SDK command — a STABLE sdk
#   PANA_VERSION         the environment's value, else the package's pin
#   PLATFORMS_PINS       the file that holds the pin (default tool/versions.env
#                        of the package root; a pin is a default)
#   PLATFORMS_PANA_LIMIT seconds pana may run (default 900)
# The claimed platforms come from pubspec.yaml, not from the environment.
# Run from the package root. Needs jq, rsync and python3 (all on CI runners).
# ────────────────────────────────────────────────────────────────────
set -euo pipefail

: "${DART:?platforms_gate: DART must be set by the caller, e.g. fvm dart}"
: "${PLATFORMS_PANA_LIMIT:=900}"   # pana resolves and analyses the snapshot

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKG_ROOT="$PWD"
# shellcheck source=ci/wait_lib.sh
. "$SCRIPT_DIR/ci/wait_lib.sh"

command -v jq >/dev/null 2>&1 || {
  echo "platforms_gate: jq not found (needed to parse pana output)" >&2
  exit 2
}

# The claim: the keys of the top-level platforms: block, e.g. "  web:".
claimed_platforms() {
  python3 - "$1" <<'PY'
import re, sys
inside, names = False, []
for line in open(sys.argv[1]).read().split("\n"):
    if re.match(r"^platforms:\s*(#.*)?$", line):
        inside = True
    elif re.match(r"^\S", line):
        inside = False
    elif inside:
        m = re.match(r"^  ([a-z][a-z0-9_]*):\s*(#.*)?$", line)
        if m:
            names.append(m.group(1))
print(" ".join(names))
PY
}

[ -f pubspec.yaml ] || {
  echo "platforms_gate: no pubspec.yaml in $PKG_ROOT" >&2
  exit 2
}
claimed="$(claimed_platforms pubspec.yaml)"
if [ -z "$claimed" ]; then
  echo "platforms_gate: FAIL — pubspec.yaml declares no platforms:; list the platforms the package supports there"
  exit 1
fi

# PANA_VERSION comes from the package's own tool/versions.env, in the package
# root, or from PLATFORMS_PINS when it names another file. Pinned so the gate
# runs the same pana pub.dev runs.
pins="${PLATFORMS_PINS:-$PWD/tool/versions.env}"
if [ -f "$pins" ]; then
  # shellcheck source=pins.sh
  . "$SCRIPT_DIR/pins.sh"
  load_pins "$pins"
fi
: "${PANA_VERSION:?platforms_gate: PANA_VERSION must be set (tool/versions.env or env)}"

$DART pub global activate pana "$PANA_VERSION" >/dev/null

# pana copies the whole package to a temp dir, so snapshot a lean rsync of the
# working tree first — excludes the gitignored build caches + any vendored
# source (each exclude is a no-op when the package has no such dir). A copy, so
# it also reflects uncommitted changes.
snap="$(mktemp -d)"
out="$(mktemp)"
trap 'rm -rf "$snap" "$out"' EXIT

rsync -a \
  --exclude='/.git' \
  --exclude='/vendor' \
  --exclude='.dart_tool' \
  --exclude='/build' \
  --exclude='/build_output' \
  --exclude='/test-results' \
  --exclude='/example/build' \
  ./ "$snap/"

# In the SNAPSHOT only: the platforms: block is removed (pana would trust it),
# and path dependencies are made absolute, because pana strips
# dependency_overrides before it resolves and sets pubspec_overrides.yaml aside.
# A dependency_overrides entry, of either file, that is
# a path override turns the same-named dependency into that path; a path
# dependency with a relative path is resolved against the package root.
# flutter: plugin: platforms: is not the top-level block and stays.
rewrite_snapshot() {
  python3 - "$1" "$2" <<'PY'
import os, re, sys
path, root = sys.argv[1], sys.argv[2]
lines = open(path).read().split("\n")

def top_level(lines):
    keys = []
    for i, line in enumerate(lines):
        if re.match(r"^[A-Za-z_]", line):
            keys.append((line.split(":")[0], i))
    spans = {}
    for k, (name, start) in enumerate(keys):
        end = keys[k + 1][1] if k + 1 < len(keys) else len(lines)
        spans[name] = (start, end)
    return spans

def entries(lines, start, end):
    found = []
    i = start + 1
    while i < end:
        m = re.match(r"^  ([A-Za-z0-9_]+):", lines[i])
        if not m:
            i += 1
            continue
        j = i + 1
        while j < end and lines[j].startswith("    "):
            j += 1
        found.append((m.group(1), i, j))
        i = j
    return found

def absolute(p):
    return p if p.startswith("/") else os.path.normpath(os.path.join(root, p))

spans = top_level(lines)
edits = []
overrides = {}
if "dependency_overrides" in spans:
    for name, h, j in entries(lines, *spans["dependency_overrides"]):
        body = lines[h + 1:j]
        if lines[h] == "  " + name + ":" and len(body) == 1 and re.match(r"^    path: \S", body[0]):
            overrides[name] = absolute(body[0][len("    path: "):].strip())
            edits.append((h + 1, j, ["    path: " + overrides[name]]))
# pub reads the section of pubspec_overrides.yaml in place of the pubspec's
# whole section, never beside it. The file also holds overrides of packages this
# one does not name, so a name with no matching dependency is no fault there.
local = os.path.join(os.path.dirname(path), "pubspec_overrides.yaml")
from_file = False
if os.path.exists(local):
    local_lines = open(local).read().split("\n")
    local_spans = top_level(local_lines)
    if "dependency_overrides" in local_spans:
        from_file = True
        overrides = {}
        for name, h, j in entries(local_lines, *local_spans["dependency_overrides"]):
            body = local_lines[h + 1:j]
            if len(body) == 1 and re.match(r"^    path: \S", body[0]):
                overrides[name] = absolute(body[0][len("    path: "):].strip())
seen = set()
for section in ("dependencies", "dev_dependencies"):
    if section not in spans:
        continue
    for name, h, j in entries(lines, *spans[section]):
        seen.add(name)
        if name in overrides:
            edits.append((h, j, ["  " + name + ":", "    path: " + overrides[name]]))
            continue
        for k in range(h + 1, j):
            m = re.match(r"^    path: (\S.*)$", lines[k])
            if m and not m.group(1).startswith("/"):
                edits.append((k, k + 1, ["    path: " + absolute(m.group(1).strip())]))
for name in overrides:
    if name not in seen and not from_file:
        sys.stderr.write("platforms_gate: FAIL — dependency_overrides path '%s' has no matching dependency in dependencies: or dev_dependencies:\n" % name)
        sys.exit(1)
if "platforms" in spans and re.match(r"^platforms:\s*(#.*)?$", lines[spans["platforms"][0]]):
    start, end = spans["platforms"]
    edits.append((start, end, []))
for start, end, new in sorted(edits, key=lambda e: e[0], reverse=True):
    lines[start:end] = new
open(path, "w").write("\n".join(lines))
PY
}
rewrite_snapshot "$snap/pubspec.yaml" "$PKG_ROOT"

pana_run() {
  ( cd "$snap" && $DART pub global run pana --json . ) > "$out" 2>/dev/null || true
}

# pana's run ends at its limit: a hung run is a named failure, not a stalled CI job.
pana_status=0
BOUNDED_SUBJECT=platforms_gate bounded "$PLATFORMS_PANA_LIMIT" pana_run || pana_status=$?
if [ "$pana_status" = 124 ]; then
  echo "platforms_gate: FAIL — pana did not finish in $PLATFORMS_PANA_LIMIT seconds (PLATFORMS_PANA_LIMIT)"
  exit 1
fi

if ! jq -e '.tags' "$out" >/dev/null 2>&1; then
  echo "platforms_gate: pana produced no tags — run '$DART pub global run pana .' to see why"
  exit 1
fi

pana_used="$(jq -r '.runtimeInfo.panaVersion // "?"' "$out")"

missing=""
for platform in $claimed; do
  if ! jq -e --arg t "platform:$platform" '.tags | index($t)' "$out" >/dev/null 2>&1; then
    missing="$missing $platform"
  fi
done

if [ -n "$missing" ]; then
  echo "platforms_gate: FAIL (pana $pana_used) — package no longer supports:$missing"
  echo "  pana detected:"
  jq -r '.tags[] | select(startswith("platform:"))' "$out" | sed 's/^/    /'
  echo "  pana's explanation:"
  jq -r '.report.sections[]? | select(.id == "platform") | .summary' "$out" | sed 's/^/    /'
  exit 1
fi

echo "platforms_gate: OK (pana $pana_used) — every claimed platform is inferred from the code ($claimed)"
