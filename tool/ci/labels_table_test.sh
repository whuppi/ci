#!/usr/bin/env bash
# Tests: actions/plan/classes.sh
# Holds tool/labels.json and tool/labels_kinds.json: every label has a known
# kind, target and setter; a request names a class and starts with test-; the
# class colours the sync computes differ from each other and from every kind's
# colour; the file is in its order; every description fits GitHub; the class
# list is the support tool's RowClass; the facts and roles are unique; every
# single request and every pair of requests gives the union of what each adds,
# as actions/plan/classes.sh decides it; and every label a posted body
# names is in the table. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
labels="$root/tool/labels.json"
kinds="$root/tool/labels_kinds.json"
classes_sh="$root/actions/plan/classes.sh"
types="$root/tool/support_matrix/lib/src/types.dart"
sync_sh="$here/sync_labels.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

command -v jq > /dev/null || fail "jq is not installed"

jq -e '.kinds | map(.kind) == ["class","key","request","state","stage"]' "$kinds" > /dev/null \
  || fail "the kinds of tool/labels_kinds.json are not class, key, request, state, stage in that order"
jq -e 'all(.[]; .kind as $k | ["class","key","request","state","stage"] | index($k) != null)' "$labels" > /dev/null \
  || fail "a label has a kind the table does not know: $(jq -r '.[] | select(.kind as $k | ["class","key","request","state","stage"] | index($k) == null) | .name' "$labels")"
jq -e 'all(.[]; .target == "issue" or .target == "pull-request" or .target == "both")' "$labels" > /dev/null \
  || fail "a label has a target that is not issue, pull-request or both"
jq -e 'all(.[]; .setter == "machine" or .setter == "person" or .setter == "either")' "$labels" > /dev/null \
  || fail "a label has a setter that is not machine, person or either"
jq -e 'all(.[]; .name | test("^[a-z0-9]+(-[a-z0-9]+)*$"))' "$labels" > /dev/null \
  || fail "a label name is not lower-case words joined by hyphens: $(jq -r '.[] | select(.name | test("^[a-z0-9]+(-[a-z0-9]+)*$") | not) | .name' "$labels")"
ok "every label has a known kind, a target, a setter and a lower-case name"

jq -e 'all(.[] | select(.kind == "request"); .name | startswith("test-"))' "$labels" > /dev/null \
  || fail "a request does not start with test-"
jq -e 'all(.[] | select(.kind != "request"); .name | startswith("test-") | not)' "$labels" > /dev/null \
  || fail "a label of another kind starts with test-"
ok "a request starts with test-, and no other kind does"

jq -e 'all(.[] | select(.kind == "request"); .adds == "every class" or ((.adds | type) == "array" and (.adds | length) > 0))' "$labels" > /dev/null \
  || fail "a request has no adds"
jq -e --slurpfile k "$kinds" '
  ($k[0].classes | map(.name)) as $all
  | all(.[] | select(.kind == "request"); .adds
      | if type == "string" then true else all(.[]; . as $c | $all | index($c) != null) end)' "$labels" > /dev/null \
  || fail "a request adds a class the table does not list"
ok "every request adds classes the table lists"

jq -e --slurpfile k "$kinds" '
  ($k[0].classes | map(select(.taken_by != "every pull request") | .name)) as $rare
  | ([.[] | select(.kind == "request") | .adds
      | if type == "string" then ($k[0].classes | map(.name)) else . end | .[]]) as $reached
  | all($rare[]; . as $c | $reached | index($c) != null)' "$labels" > /dev/null \
  || fail "a rarer class has no request label that adds it"
ok "every class no pull request takes has a request that adds it"

# The support tool names each class in rowClassName (types.dart); an empty
# read fails loudly instead of comparing nothing.
tool_classes="$(grep -oE "RowClass\.[A-Za-z]+ => '[a-z-]+'" "$types" | sed -E "s/.*'([a-z-]+)'/\1/" | sort | tr '\n' ' ' || true)"
[ -n "$tool_classes" ] || fail "no class names read from rowClassName in $types"
table_classes="$(jq -r '.classes[].name' "$kinds" | sort | tr '\n' ' ')"
[ "$tool_classes" = "$table_classes" ] \
  || fail "the classes of tool/labels_kinds.json ($table_classes) are not the support tool's RowClass ($tool_classes)"
ok "the class list is the support tool's RowClass"

# The palette and the kinds: each kind's colour is a palette colour, no two
# kinds share one, and a class carries no colour of its own (the sync computes).
jq -e --slurpfile k "$kinds" -n '
  ($k[0].palette.colours | to_entries | map(.value)) as $p
  | all($k[0].kinds[] | select(.colour != null) | .colour; . as $c | $p | index($c) != null)' > /dev/null \
  || fail "a kind's colour is not in the palette"
jq -e --slurpfile k "$kinds" -n '[$k[0].kinds[] | .colour | select(. != null)] as $c | ($c | length) == ($c | unique | length)' > /dev/null \
  || fail "two kinds share a colour"
jq -e 'all(.[]; has("color") | not)' "$labels" > /dev/null \
  || fail "a label carries a colour: the sync computes a class's colour and takes a kind's from the kind"
ok "the palette holds every kind's colour, and no two kinds share one"

# The class colours the sync computes: each differs from every other class and
# from every kind's colour.
cat > "$dir/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in *--paginate*) exit 0 ;; esac
echo "$*" >> "$CALLS"
exit 0
STUB
chmod +x "$dir/gh"
: > "$dir/calls"
mkdir -p "$dir/bin"
mv "$dir/gh" "$dir/bin/gh"
env PATH="$dir/bin:$PATH" CALLS="$dir/calls" FIX=/dev/null REPO=o/r GH_TOKEN=x \
  SYNC_LABELS_SHARED="$labels" SYNC_LABELS_KINDS="$kinds" SYNC_LABELS_EXTRA=/dev/null \
  bash "$sync_sh" > "$dir/sync.out" 2>&1 || fail "the sync refused the table: $(cat "$dir/sync.out")"
class_colours="$(jq -r '.[] | select(.kind == "class") | .name' "$labels" | while IFS= read -r n; do
  sed -n -E "s/.*-f name=$n -f color=([0-9A-F]{6}).*/\1/p" "$dir/calls" | sed -n 1p; done)"
[ "$(wc -l < <(printf '%s\n' "$class_colours"))" -eq "$(jq '[.[] | select(.kind == "class")] | length' "$labels")" ] \
  || fail "the sync gave a class no colour: $class_colours"
distinct="$(printf '%s\n' "$class_colours" | sort -u | wc -l | tr -d ' ')"
[ "$distinct" = "$(printf '%s\n' "$class_colours" | wc -l | tr -d ' ')" ] \
  || fail "two classes share a colour: $(echo $class_colours)"
kind_colours="$(jq -r '.kinds[] | select(.colour != null) | .colour' "$kinds")"
for c in $class_colours; do
  grep -qxF "$c" <<< "$kind_colours" && fail "a class colour $c is a kind's colour"
done
ok "every class colour the sync computes differs from the others and from every kind's colour"

jq -e 'all(.[]; (.description | length) <= 100)' "$labels" > /dev/null \
  || fail "a description is over 100 characters: $(jq -r '.[] | select((.description | length) > 100) | .name' "$labels")"
jq -e 'all(.[] | select(.kind == "request"); .description | contains("Taken off on a push"))' "$labels" > /dev/null \
  || fail "a request does not say it is taken off on a push"
jq -e 'all(.[] | select(.kind != "request"); .description | contains("taken off on a push") | not)' "$labels" > /dev/null \
  || fail "a label that is not a request says it is taken off on a push"
ok "every description fits GitHub; a request says it is taken off on a push, no other label does"

# The facts a script reads for a label: a title type, a branch pair. Roles and
# renamed_from names are each held once.
jq -e 'all(.[] | select(has("fact")) | .fact; (keys | length) == 1)' "$labels" > /dev/null \
  || fail "a fact names more than one kind of fact"
jq -e '[.[] | select(has("fact")) | .fact | to_entries[] | .key] | unique == ["pair","title"]' "$labels" > /dev/null \
  || fail "a fact is neither a title type nor a branch pair"
jq -e '[.[] | select(has("role")) | .role] | (length == (unique | length))' "$labels" > /dev/null \
  || fail "two labels share a role"
jq -e '[.[] | select(has("renamed_from")) | .renamed_from] | (length == (unique | length))' "$labels" > /dev/null \
  || fail "two labels take the same renamed_from"
jq -e '[.[] | .name] as $names | all(.[] | select(has("renamed_from")); .renamed_from as $o | $names | index($o) == null)' "$labels" > /dev/null \
  || fail "a renamed_from is still a name of the table"
ok "facts, roles and renamed_from names are each held once"

jq -e --slurpfile k "$kinds" -n --slurpfile l "$labels" '
  ($k[0].kinds | map({key: .kind, value: .order}) | from_entries) as $o
  | $l[0] == ($l[0] | sort_by([$o[.kind], .name]))' > /dev/null \
  || fail "tool/labels.json is not sorted by kind, then name"
ok "tool/labels.json is sorted by kind, then name"

# A posted body names a label only by the table's name.
table_names="$(jq -r '.[].name' "$labels")"
for file in "$root"/tool/ci/*_body.md "$root/tool/ci/refresh_lockfiles.sh"; do
  while IFS= read -r named; do
    [ -n "$named" ] || continue
    grep -qxF -- "$named" <<< "$table_names" \
      || fail "$(basename "$file") names the label $named, which tool/labels.json does not have"
  done < <(grep -oE '`(test|upgrade|ci|bot|hosted|fix|kept|ledger)-[a-z-]+`' "$file" | tr -d '`' | sort -u)
done
ok "every label a posted body names is in tool/labels.json"

all="$(jq -r '.classes[].name' "$kinds" | tr '\n' ' ')"
requests="$(jq -r '[.[] | select(.kind == "request") | .name] | join(" ")' "$labels")"
expect() {  # expect <JSON array of label names>: the classes the table says
  jq -cn --slurpfile t "$labels" --slurpfile k "$kinds" --argjson L "$1" '
    ($k[0].classes | map(.name)) as $all
    | ($k[0].classes | map(select(.taken_by == "every pull request") | .name)) as $always
    | ([$t[0][] | select(.kind == "request") | .name as $n | select($L | index($n) != null) | .adds]) as $adds
    | ($always + ([$adds[] | if . == "every class" then $all else . end] | flatten)) as $got
    | [$all[] | . as $c | select($got | index($c) != null)]'
}
run_classes() {  # run_classes <BASE_REF> <JSON array of label names>
  # Whether the merge starts a release needs a repository; an empty script answers no.
  env -i PATH="$PATH" PLAN_STARTS_RELEASE=/dev/null EVENT=pull_request BASE_REF="$1" LABELS="$2" bash "$classes_sh" 2>/dev/null
}
every="$(jq -cn --arg all "$all" '$all | split(" ") | map(select(. != ""))')"
count=0
for a in $requests; do
  L="$(jq -cn --arg a "$a" '[$a]')"
  got="$(run_classes dev "$L")"
  want="$(expect "$L")"
  [ "$got" = "$want" ] || fail "label $a alone on dev: classes.sh gave $got, the table says $want"
  got="$(run_classes prod "$L")"
  [ "$got" = "$every" ] || fail "label $a alone on prod: classes.sh gave $got, every class is $every"
  count=$((count + 1))
done
for a in $requests; do
  for b in $requests; do
    [[ "$a" < "$b" ]] || continue
    L="$(jq -cn --arg a "$a" --arg b "$b" '[$a, $b]')"
    got="$(run_classes dev "$L")"
    want="$(expect "$L")"
    [ "$got" = "$want" ] || fail "labels $a and $b on dev: classes.sh gave $got, the table says $want"
    count=$((count + 1))
  done
done
ok "every request alone and every pair gives the table's classes, on dev and on prod ($count cases)"

echo "labels_table_test: all cases pass"
