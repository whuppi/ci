#!/usr/bin/env bash
# Proves sync_labels.sh offline: a stub gh records every call and answers the
# label list from a fixture. Covers: a new label is created, an existing one
# patched, an unlisted one deleted; a name in both manifests is the
# repository's own (the shared line is dropped, no double call); no extra
# file still syncs the shared list; a failed API call aborts the run before
# the deletes; an unset REPO fails. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/repo/.github"
# the stub answers the label list from $FIX; FAIL_ON=<method> makes that API
# call fail, FAIL_LIST=1 makes the list fail.
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
if [ "$1" = api ] && [ "$2" = --paginate ]; then
  [ "${FAIL_LIST:-0}" = 1 ] && exit 1
  cat "$FIX"
  exit 0
fi
if [ "$1" = api ]; then
  method="$2"
  [ "$method" = "-X" ] && method="$3"
  if [ -n "${FAIL_ON:-}" ] && [ "$method" = "$FAIL_ON" ]; then exit 1; fi
fi
exit 0
STUB
chmod +x "$dir/bin/gh"

# set_shared <json objects...> / set_extra / set_existing <names...>: the
# label files hold one JSON array.
array() { local sep="[" out=""; for x in "$@"; do out="$out$sep$x"; sep=","; done; printf '%s]\n' "$out"; }
set_shared() { array "$@" > "$dir/repo/tool_labels.json"; }
set_extra() { array "$@" > "$dir/repo/labels.extra.json"; }
set_existing() { : > "$dir/existing"; local x; for x in "$@"; do printf '%s\n' "$x" >> "$dir/existing"; done; }

run() {  # calls land in $dir/calls; output in $dir/out; status in $status
  : > "$dir/calls"
  : > "$dir/out"
  status=0
  (cd "$dir/repo" && env PATH="$dir/bin:$PATH" CALLS="$dir/calls" FIX="$dir/existing" \
    SYNC_LABELS_SHARED=tool_labels.json SYNC_LABELS_EXTRA=labels.extra.json \
    REPO=o/r GH_TOKEN=x bash "$here/sync_labels.sh") > "$dir/out" 2>&1 || status=$?
}
called() { grep -F -- "$1" "$dir/calls" > /dev/null || fail "no call '$1': $(cat "$dir/calls")"; }
not_called() { grep -F -- "$1" "$dir/calls" > /dev/null && fail "unexpected call '$1': $(cat "$dir/calls")"; return 0; }

lab() {
  printf '{"name":"%s","color":"%s","description":"%s"}' "$1" "$2" "$3"
}

set_shared "$(lab bug aa0000 'a defect')" "$(lab feature 00aa00 'a want')" "$(lab domain 0000aa 'shared copy')"
set_extra "$(lab domain fff000 'the repository copy wins')" "$(lab local 111111 'a repository label')"
set_existing bug stale-thing
run
[ "$status" = 0 ] || fail "a normal sync exited $status: $(cat "$dir/out")"
called "gh api -X PATCH repos/o/r/labels/bug -f color=aa0000 -f description=a defect --silent"
called "gh api -X POST repos/o/r/labels -f name=feature -f color=00aa00 -f description=a want --silent"
called "gh api -X POST repos/o/r/labels -f name=domain -f color=fff000 -f description=the repository copy wins --silent"
called "gh api -X POST repos/o/r/labels -f name=local -f color=111111 -f description=a repository label --silent"
called "gh api -X DELETE repos/o/r/labels/stale-thing --silent"
not_called "-f name=domain -f color=0000aa"
grep -F "created  feature" "$dir/out" > /dev/null || fail "no created line: $(cat "$dir/out")"
ok "a new label is created, an existing one patched, an unlisted one deleted, and a shared name carried by the repository yields exactly one call with the repository's values"

set_existing bug feature domain unrelated
rm "$dir/repo/labels.extra.json"
run
[ "$status" = 0 ] || fail "a sync without the extra file exited $status: $(cat "$dir/out")"
called "gh api -X PATCH repos/o/r/labels/domain -f color=0000aa"
called "gh api -X DELETE repos/o/r/labels/unrelated --silent"
ok "no extra file still syncs the shared list, and only labels outside it are deleted"

set_shared "$(lab bug aa0000 'a defect')"
set_existing ok-label
FAIL_ON=POST run
[ "$status" = 1 ] || fail "a failed create exited $status, expected 1"
not_called "gh api -X DELETE"
ok "a failed API call aborts the run before the deletes"

status=0
(cd "$dir/repo" && env PATH="$dir/bin:$PATH" REPO= SYNC_LABELS_SHARED=tool_labels.json bash "$here/sync_labels.sh") > "$dir/out" 2>&1 || status=$?
[ "$status" = 1 ] || fail "an unset REPO exited $status, expected 1"
grep -F "REPO is not set" "$dir/out" > /dev/null || fail "no message: $(cat "$dir/out")"
ok "an unset REPO fails before any call"

set_shared "$(lab bug aa0000 'a defect')" "$(lab long 00aa00 "$(printf 'x%.0s' $(seq 1 101))")"
set_existing bug
run
[ "$status" = 1 ] || fail "a description of 101 characters exited $status, expected 1"
grep -F "over GitHub's 100 characters: long" "$dir/out" > /dev/null || fail "the long label is not named: $(cat "$dir/out")"
[ ! -s "$dir/calls" ] || fail "a call was made before the refusal: $(cat "$dir/calls")"
ok "a description over 100 characters stops the sync before any call, naming the label"

[ -z "$(jq -r '.[] | select((.description // "") | length > 100) | .name' "$here/../labels.json")" ] ||
  fail "tool/labels.json holds a description over 100 characters"
ok "every description of tool/labels.json fits GitHub's 100 characters"

echo "sync_labels_test: all cases pass"
