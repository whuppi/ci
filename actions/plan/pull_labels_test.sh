#!/usr/bin/env bash
# Tests of pull_labels.sh: a stub gh answers for the pull request. Covers: a label
# that is on the pull request and not in the event, one that was taken off since, a
# read that fails, hangs or answers something else, and a run of no pull request.
# Offline; needs jq.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
mkdir "$dir/bin"
cat > "$dir/bin/gh" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$dir/calls"
[ "\$2" = repos/whuppi/demo/pulls/7 ] || { echo "gh: \$2" >&2; exit 1; }
[ ! -f "$dir/hang" ] || sleep 5
[ -f "$dir/pull.json" ] || { echo "gh: HTTP 502" >&2; exit 1; }
jq -r "\$4" < "$dir/pull.json"
EOF
chmod +x "$dir/bin/gh"

fail() { echo "FAIL: $1" >&2; exit 1; }
# read_labels <name> <expected labels> <expected read> VAR=value...
read_labels() {
  local name="$1" labels="$2" read="$3"
  shift 3
  : > "$dir/result"
  : > "$dir/calls"
  env -i PATH="$dir/bin:$PATH" RESULT_FILE="$dir/result" REPOSITORY=whuppi/demo PULL_NUMBER=7 EVENT=pull_request GH_TOKEN=t "$@" \
    bash "$here/pull_labels.sh" > "$dir/out" 2>&1 || fail "$name: exit $?: $(cat "$dir/out")"
  [ "$(cat "$dir/result")" = "labels=$labels"$'\n'"read=$read" ] || fail "$name: got $(cat "$dir/result")"
  echo "ok: $name"
}

echo '{"labels":[{"name":"bug"},{"name":"test-all"}]}' > "$dir/pull.json"
read_labels "a label that is on the pull request and not in the event" '["bug","test-all"]' true EVENT_LABELS='["bug"]'
echo '{"labels":[]}' > "$dir/pull.json"
read_labels "a label of the event that was taken off since" '[]' true EVENT_LABELS='["test-all"]'

read_labels "a push has no pull request to read" '[]' true EVENT=push EVENT_LABELS=null
[ ! -s "$dir/calls" ] || fail "a push asked GitHub: $(cat "$dir/calls")"
read_labels "labels given on a push are passed on, for the notice that ignores them" '["test-all"]' true EVENT=push EVENT_LABELS='["test-all"]'

echo '{"message":"no"}' > "$dir/pull.json"
read_labels "an answer without labels is no answer" '["bug"]' false EVENT_LABELS='["bug"]'
rm "$dir/pull.json"
read_labels "a read that fails says so and gives the event's own" '["bug"]' false EVENT_LABELS='["bug"]'
read_labels "a run without a pull request number cannot read" '[]' false PULL_NUMBER= EVENT_LABELS=
touch "$dir/hang"
read_labels "a read that never ends is ended at the limit" '[]' false PLAN_LABELS_LIMIT=1 EVENT_LABELS='[]'

# The plan's other steps get what was read, never the event's labels as today's.
wired() {
  local got
  got="$(yq -r ".runs.steps[] | select(.id == \"$1\") | .env.$2" "$here/action.yml")"
  [ "$got" = "$3" ] || fail "action.yml: $2 of the step $1 is $got"
}
for step in "classes LABELS" "runners PR_LABELS"; do
  wired $step '${{ steps.labels.outputs.labels }}'
  wired "${step% *}" LABELS_READ '${{ steps.labels.outputs.read }}'
done
wired classes RUN_ATTEMPT '${{ github.run_attempt }}'
echo "ok: the classes and the runners are decided from the labels that were read"

echo "pull_labels_test: all cases pass"
