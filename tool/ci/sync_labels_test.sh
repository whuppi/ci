#!/usr/bin/env bash
# Proves sync_labels.sh offline: a stub gh records every call and answers the
# label list from a fixture. Covers: a new label is created, an existing one
# patched, an unlisted one deleted; a name in both manifests is the
# repository's own; no extra file still syncs the shared list; a failed API
# call aborts the run before the deletes; an unset REPO fails; a colour comes
# from the kind, and a class's from the order of the classes; a renamed_from
# renames in place and keeps the label, is a no-op when the old name is absent,
# and two labels renaming one name are refused; a label the table refuses stops
# the sync before any call. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/repo/.github"
: > "$dir/issues"
# the stub answers the label list from $FIX; FAIL_ON=<method> makes that API
# call fail, FAIL_LIST=1 makes the list fail.
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
if [ "$1" = api ] && [ "$2" = --paginate ]; then
  [ "${FAIL_LIST:-0}" = 1 ] && exit 1
  case "$3" in *"/issues?"*) cat "$ISSUES"; exit 0 ;; esac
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

# The table's kinds and palette, as the sync reads them. The palette's colours
# that no kind uses are the classes' first colours: E69F00 009E73 F0E442 0072B2.
cat > "$dir/repo/kinds.json" <<'KINDS'
{
  "palette": { "colours": { "black": "000000", "orange": "E69F00", "sky-blue": "56B4E9", "bluish-green": "009E73", "yellow": "F0E442", "blue": "0072B2", "vermilion": "D55E00", "reddish-purple": "CC79A7" } },
  "kinds": [
    { "kind": "class",   "colour": null },
    { "kind": "key",     "colour": "000000" },
    { "kind": "request", "colour": "D55E00" },
    { "kind": "state",   "colour": "CC79A7" },
    { "kind": "stage",   "colour": "56B4E9" }
  ]
}
KINDS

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
  (cd "$dir/repo" && env PATH="$dir/bin:$PATH" CALLS="$dir/calls" FIX="$dir/existing" ISSUES="$dir/issues" \
    SYNC_LABELS_SHARED=tool_labels.json SYNC_LABELS_EXTRA=labels.extra.json \
    SYNC_LABELS_KINDS=kinds.json \
    REPO=o/r GH_TOKEN=x bash "$here/sync_labels.sh") > "$dir/out" 2>&1 || status=$?
}
called() { grep -F -- "$1" "$dir/calls" > /dev/null || fail "no call '$1': $(cat "$dir/calls")"; }
not_called() { grep -F -- "$1" "$dir/calls" > /dev/null && fail "unexpected call '$1': $(cat "$dir/calls")"; return 0; }

# lab <name> <kind> <description> [colour]: a class is given no colour by the
# table; any other kind takes none either, so the colour argument is for the
# refusal cases only.
lab() {
  if [ -n "${4-}" ]; then
    printf '{"name":"%s","kind":"%s","color":"%s","description":"%s"}' "$1" "$2" "$4" "$3"
  else
    printf '{"name":"%s","kind":"%s","description":"%s"}' "$1" "$2" "$3"
  fi
}
# renamed <name> <kind> <description> <old name>: a label renamed from its old name.
renamed() { printf '{"name":"%s","kind":"%s","renamed_from":"%s","description":"%s"}' "$1" "$2" "$4" "$3"; }

set_shared "$(lab bug class 'a defect')" "$(lab test-all request 'every row')" "$(lab domain class 'shared copy')"
set_extra "$(lab domain class 'the repository copy wins')" "$(lab local stage 'a repository label')"
set_existing bug stale-thing
run
[ "$status" = 0 ] || fail "a normal sync exited $status: $(cat "$dir/out")"
called "gh api -X PATCH repos/o/r/labels/bug -f color=E69F00 -f description=a defect --silent"
called "gh api -X POST repos/o/r/labels -f name=test-all -f color=D55E00 -f description=every row --silent"
called "gh api -X POST repos/o/r/labels -f name=domain -f color=009E73 -f description=the repository copy wins --silent"
called "gh api -X POST repos/o/r/labels -f name=local -f color=56B4E9 -f description=a repository label --silent"
called "gh api -X DELETE repos/o/r/labels/stale-thing --silent"
not_called "-f name=domain -f color=009E73 -f description=shared copy"
grep -F "created  test-all" "$dir/out" > /dev/null || fail "no created line: $(cat "$dir/out")"
ok "a new label is created with its kind's colour, an existing one patched, an unlisted one deleted, and a shared name carried by the repository yields exactly one call with the repository's values"

set_existing bug feature domain unrelated
rm "$dir/repo/labels.extra.json"
run
[ "$status" = 0 ] || fail "a sync without the extra file exited $status: $(cat "$dir/out")"
called "gh api -X PATCH repos/o/r/labels/domain -f color=009E73"
called "gh api -X DELETE repos/o/r/labels/unrelated --silent"
ok "no extra file still syncs the shared list, and only labels outside it are deleted"

set_shared "$(lab bug class 'a defect')"
set_existing ok-label
FAIL_ON=POST run
[ "$status" = 1 ] || fail "a failed create exited $status, expected 1"
not_called "gh api -X DELETE"
ok "a failed API call aborts the run before the deletes"

status=0
(cd "$dir/repo" && env PATH="$dir/bin:$PATH" REPO= SYNC_LABELS_SHARED=tool_labels.json SYNC_LABELS_KINDS=kinds.json bash "$here/sync_labels.sh") > "$dir/out" 2>&1 || status=$?
[ "$status" = 1 ] || fail "an unset REPO exited $status, expected 1"
grep -F "REPO is not set" "$dir/out" > /dev/null || fail "no message: $(cat "$dir/out")"
ok "an unset REPO fails before any call"

set_shared "$(lab bug class 'a defect')" "$(lab long request "$(printf 'x%.0s' $(seq 1 101))")"
set_existing bug
run
[ "$status" = 1 ] || fail "a description of 101 characters exited $status, expected 1"
grep -F "over GitHub's 100 characters: long" "$dir/out" > /dev/null || fail "the long label is not named: $(cat "$dir/out")"
[ ! -s "$dir/calls" ] || fail "a call was made before the refusal: $(cat "$dir/calls")"
ok "a description over 100 characters stops the sync before any call, naming the label"

set_shared "$(lab bug request 'a request that carries a colour' D55E00)"
set_existing
run
[ "$status" = 1 ] || fail "a request with a colour exited $status, expected 1"
grep -F "label bug is a request" "$dir/out" > /dev/null || fail "the colour refusal does not name the label: $(cat "$dir/out")"
[ ! -s "$dir/calls" ] || fail "a call was made before the colour refusal: $(cat "$dir/calls")"
ok "a request line with a colour is refused before any call, naming the label"

set_shared "$(lab bug class 'a class that carries a colour' E69F00)"
run
[ "$status" = 1 ] || fail "a class with a colour exited $status, expected 1"
grep -F "class bug carries a colour" "$dir/out" > /dev/null || fail "no class refusal: $(cat "$dir/out")"
ok "a class line with a colour is refused, since the colour is the table's order"

set_shared "$(lab bug mystery 'a label of a kind the table does not know')"
run
[ "$status" = 1 ] || fail "an unknown kind exited $status, expected 1"
grep -F "label bug has no kind the table knows" "$dir/out" > /dev/null || fail "no kind refusal: $(cat "$dir/out")"
ok "a label of a kind the table does not know is refused before any call"

set_shared "$(lab c1 class d)" "$(lab c2 class d)" "$(lab c3 class d)" "$(lab c4 class d)" "$(lab c5 class d)" "$(lab c6 class d)" "$(lab c7 class d)" "$(lab c8 class d)" "$(lab c9 class d)"
set_existing
run
[ "$status" = 1 ] || fail "nine classes exited $status, expected 1"
grep -F "there are 9 classes and 8 colours" "$dir/out" > /dev/null || fail "no colour count: $(cat "$dir/out")"
ok "more classes than colours (the four free palette colours and their four tints) is refused before any call"

set_shared "$(lab bug class 'a defect')" "$(lab domain class 'a second class')"
set_existing
run
[ "$status" = 0 ] || fail "two classes exited $status: $(cat "$dir/out")"
called "gh api -X POST repos/o/r/labels -f name=bug -f color=E69F00"
called "gh api -X POST repos/o/r/labels -f name=domain -f color=009E73"
ok "classes take the palette's colours in the order of the manifest"

set_shared "$(renamed ledger-new key 'the ledger' ledger-old)"
set_existing ledger-old
run
[ "$status" = 0 ] || fail "a rename exited $status: $(cat "$dir/out")"
called "gh api -X PATCH repos/o/r/labels/ledger-old -f new_name=ledger-new --silent"
not_called "gh api -X DELETE repos/o/r/labels/ledger-old"
not_called "gh api -X POST repos/o/r/labels -f name=ledger-new"
called "gh api -X PATCH repos/o/r/labels/ledger-new -f color=000000"
ok "a rename renames the label in place, so the old name is never deleted and the new one is never created"

set_shared "$(renamed ledger-new key 'the ledger' ledger-old)"
set_existing unrelated
run
[ "$status" = 0 ] || fail "a rename of an absent label exited $status: $(cat "$dir/out")"
not_called "new_name="
called "gh api -X POST repos/o/r/labels -f name=ledger-new -f color=000000"
ok "a renamed_from that names no label GitHub has is a no-op: the new label is created"

set_shared "$(renamed ledger-new key 'the ledger' ledger-old)" "$(renamed ledger-other key 'the other' ledger-old)"
set_existing ledger-old
run
[ "$status" = 1 ] || fail "two labels renaming one name exited $status, expected 1"
grep -F "two labels rename ledger-old" "$dir/out" > /dev/null || fail "no duplicate-rename message: $(cat "$dir/out")"
[ ! -s "$dir/calls" ] || fail "a call was made before the duplicate-rename refusal: $(cat "$dir/calls")"
ok "two labels renaming one name are refused before any call"

set_shared "$(renamed ledger-new key 'the ledger' ledger-old)"
set_existing ledger-old ledger-new
printf '5\n9\n' > "$dir/issues"
run
[ "$status" = 0 ] || fail "a rename into an existing name exited $status: $(cat "$dir/out")"
called "gh api --paginate repos/o/r/issues?labels=ledger-old&state=all&per_page=100 --jq .[].number"
called "gh api -X POST repos/o/r/issues/5/labels -f labels[]=ledger-new --silent"
called "gh api -X DELETE repos/o/r/issues/5/labels/ledger-old --silent"
called "gh api -X POST repos/o/r/issues/9/labels -f labels[]=ledger-new --silent"
called "gh api -X DELETE repos/o/r/issues/9/labels/ledger-old --silent"
called "gh api -X DELETE repos/o/r/labels/ledger-old --silent"
not_called "new_name="
not_called "gh api -X DELETE repos/o/r/issues/5/labels/ledger-new"
grep -F "moved    #5 from ledger-old to ledger-new" "$dir/out" > /dev/null || fail "no line for issue 5: $(cat "$dir/out")"
grep -F "moved    #9 from ledger-old to ledger-new" "$dir/out" > /dev/null || fail "no line for issue 9: $(cat "$dir/out")"
grep -F "moved 2 issues and pull requests from ledger-old to ledger-new" "$dir/out" > /dev/null || fail "no total: $(cat "$dir/out")"
ok "when both names exist, every issue and pull request of the old label moves to the new one, each printed, before the old label is deleted"

printf '' > "$dir/issues"
run
[ "$status" = 0 ] || fail "a rename into an existing name with no issues exited $status"
grep -F "moved 0 issues and pull requests from ledger-old to ledger-new" "$dir/out" > /dev/null || fail "no zero total: $(cat "$dir/out")"
called "gh api -X DELETE repos/o/r/labels/ledger-old --silent"
ok "an old label with no issues moves none and is still deleted"

set_shared "$(lab bug class 'a defect')"
set_extra "$(lab local stage 'a repository label')" "$(lab domain class 'out of order')"
set_existing
run
[ "$status" = 1 ] || fail "an unsorted repository file exited $status, expected 1"
grep -F "labels.extra.json is not sorted by kind, then name" "$dir/out" > /dev/null || fail "no order message: $(cat "$dir/out")"
[ ! -s "$dir/calls" ] || fail "a call was made before the order refusal: $(cat "$dir/calls")"
ok "a repository's own labels out of the table's order (kind, then name) are refused before any call"

set_extra "$(lab domain class 'in order')" "$(lab local stage 'a repository label')"
set_existing
run
[ "$status" = 0 ] || fail "a sorted repository file exited $status: $(cat "$dir/out")"
ok "a repository's own labels in the table's order sync"

# A package runs the sync from ci's tree and holds no copy of ci's two tables:
# with no override, the tables are read beside the script and the package's
# own labels.extra.json from the folder the sync runs in.
mkdir -p "$dir/pkg/.github"
printf '[%s]\n' "$(lab domain class 'a package label')" > "$dir/pkg/.github/labels.extra.json"
: > "$dir/calls"
status=0
(cd "$dir/pkg" && env PATH="$dir/bin:$PATH" CALLS="$dir/calls" FIX="$dir/existing" ISSUES="$dir/issues" \
  REPO=o/r GH_TOKEN=x bash "$here/sync_labels.sh") > "$dir/out" 2>&1 || status=$?
[ "$status" = 0 ] || fail "a package with no copy of the tables exited $status: $(cat "$dir/out")"
shared_name="$(jq -r '.[0].name' "$here/../labels.json")"
called "$shared_name"
called "domain"
ok "a package with no copy of ci's tables syncs ci's labels and its own"

echo "sync_labels_test: all cases pass"
