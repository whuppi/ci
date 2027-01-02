#!/usr/bin/env bash
# Proves judge.sh offline, against a fixture plan table: a static job must
# succeed; a table job the plan lists must succeed, and may be skipped only
# when a job it waits for did not succeed; a table job the plan does not list
# must be skipped; the plan must succeed; an ahead job that failed warns and
# never fails the gate. With no jobs given, every needed job must succeed and no
# table is read. Needs jq.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/judge.sh"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

cat > "$dir/table.json" <<'EOF'
{"jobs": [
  {"id": "rows-base", "class": "base", "grant": [], "stage": null, "waits_for": [], "same_repository": false, "one_at_a_time": false},
  {"id": "rows-base-packages-write", "class": "base", "grant": ["packages: write"], "stage": null, "waits_for": [], "same_repository": true, "one_at_a_time": false},
  {"id": "rows-base-stage-save", "class": "base", "grant": [], "stage": "save", "waits_for": [], "same_repository": false, "one_at_a_time": false},
  {"id": "rows-base-stage-restore", "class": "base", "grant": [], "stage": "restore", "waits_for": ["rows-base-stage-save"], "same_repository": false, "one_at_a_time": false},
  {"id": "rows-pairwise", "class": "pairwise", "grant": [], "stage": null, "waits_for": ["rows-base"], "same_repository": false, "one_at_a_time": false},
  {"id": "rows-ahead", "class": "ahead", "grant": [], "stage": null, "waits_for": ["rows-base"], "same_repository": false, "one_at_a_time": false}
]}
EOF

# judge <needs JSON> <jobs JSON>: runs the judge; the output is in $out, the status in $code.
judge() {
  code=0
  out=$(NEEDS="$1" JOBS="$2" TABLE="$dir/table.json" bash "$script" 2>&1) || code=$?
}

# expect <name> <status> <text the output must hold, or -> 
expect() {
  [ "$code" -eq "$2" ] || fail "$1: exit $code, expected $2: $out"
  if [ "$3" != - ]; then
    grep -F -- "$3" <<<"$out" >/dev/null || fail "$1: no '$3' in: $out"
  fi
  echo "ok: $1"
}

# absent <name> <text the output must not hold>
absent() {
  if grep -F -- "$2" <<<"$out" >/dev/null; then fail "$1: '$2' is named: $out"; fi
}

S='{"result":"success"}'
K='{"result":"skipped"}'
F='{"result":"failure"}'
C='{"result":"cancelled"}'

judge "{\"plan\":$S,\"rows-base\":$S,\"lint\":$S}" '["rows-base"]'
expect "a listed job that succeeded and a static job that succeeded pass" 0 -

judge "{\"plan\":$S,\"lint\":$K}" '[]'
expect "a static job that was skipped fails" 1 "needed job lint is skipped, but a static job must run"

judge "{\"plan\":$S,\"lint\":$F}" '[]'
expect "a static job that failed fails" 1 "needed job lint is failure, but a static job must run"

judge "{\"plan\":$S,\"lint\":$C}" '[]'
expect "a static job that was cancelled fails" 1 "needed job lint is cancelled, but a static job must run"

judge "{\"plan\":$S,\"rows-base\":$S,\"rows-pairwise\":$K}" '["rows-base","rows-pairwise"]'
expect "a listed job skipped while its waited job succeeded fails" 1 "needed job rows-pairwise is skipped, but the plan lists it and every job it waits for succeeded"

judge "{\"plan\":$S,\"rows-base\":$F,\"rows-pairwise\":$K}" '["rows-base","rows-pairwise"]'
expect "a listed job skipped because its waited job failed is not named; the failed job is" 1 "needed job rows-base is failure, but the plan lists it"
absent "the skipped job is judged on its own" "needed job rows-pairwise"

judge "{\"plan\":$S,\"rows-base-stage-save\":$F,\"rows-base-stage-restore\":$K}" '["rows-base-stage-save","rows-base-stage-restore"]'
expect "a stage skipped after its stage failed is judged on its own" 1 "needed job rows-base-stage-save is failure, but the plan lists it"
absent "the restore stage is not named" "needed job rows-base-stage-restore"

judge "{\"plan\":$S,\"rows-base\":$F}" '["rows-base"]'
expect "a listed job that failed fails" 1 "needed job rows-base is failure, but the plan lists it"

judge "{\"plan\":$S,\"rows-base\":$C}" '["rows-base"]'
expect "a listed job that was cancelled fails" 1 "needed job rows-base is cancelled, but the plan lists it"

judge "{\"plan\":$S,\"rows-base\":$S}" '[]'
expect "a table job the plan does not list that ran fails" 1 "needed job rows-base is success, but the plan does not list it: it ran outside the plan"

judge "{\"plan\":$S,\"rows-base\":$K}" '[]'
expect "a table job the plan does not list that was skipped passes" 0 -

judge "{\"plan\":$S,\"rows-ahead\":$F}" '["rows-ahead"]'
expect "a listed ahead job that failed passes" 0 "::warning::needed job rows-ahead is failure; informs"

judge "{\"plan\":$S,\"rows-ahead\":$S}" '["rows-ahead"]'
expect "a listed ahead job that succeeded passes without a warning" 0 -
absent "a green ahead job prints no warning" "::warning::"

judge "{\"plan\":$S,\"rows-ahead\":$S}" '[]'
expect "an ahead job the plan does not list that ran fails" 1 "needed job rows-ahead is success, but the plan does not list it: it ran outside the plan"

judge "{\"plan\":$F}" '[]'
expect "a failed plan fails the gate" 1 "needed job plan is failure; the gate judges every job against the plan"

judge "{\"lint\":$S}" '[]'
expect "a gate without the plan job fails" 1 "needed job plan is missing"

judge "{\"plan\":$S}" 'not json'
expect "jobs that are not a JSON array fail the gate" 1 "gate: jobs is not a JSON array of text"

judge "{\"plan\":$S}" '[]'
TABLE="$dir/absent.json" NEEDS="{\"plan\":$S}" JOBS='[]' bash "$script" > "$dir/out" 2>&1 && code=0 || code=$?
out="$(cat "$dir/out")"
expect "a missing plan table fails the gate" 1 "gate: the plan table $dir/absent.json is missing"

# a workflow with no plan gives no jobs: every needed job must succeed
unplanned() {
  code=0
  out=$(NEEDS="$1" JOBS="" TABLE="$dir/absent.json" bash "$script" 2>&1) || code=$?
}
unplanned "{\"title\":$S,\"rules\":$S}"
expect "with no plan, jobs that all succeeded pass, and no table is read" 0 -
unplanned "{\"title\":$S,\"rules\":$K}"
expect "with no plan, a skipped job fails" 1 "needed job rules is skipped, but every job of a workflow with no plan must run"
unplanned "{\"title\":$F,\"rules\":$C}"
expect "with no plan, a failed job fails" 1 "needed job title is failure"
expect "and a cancelled one beside it is named too" 1 "needed job rules is cancelled"
unplanned "{\"plan\":$F,\"rows-base\":$K}"
expect "a failed plan that gave no jobs fails as a job that did not succeed" 1 "needed job plan is failure"

# The plan's decision about the virtual Macs is repeated in the summary.
P="{\"result\":\"success\",\"outputs\":{\"runners\":$(jq -n '{"_switch": "off by the input virtual-macs"} | tojson')}}"
GITHUB_STEP_SUMMARY="$dir/summary" judge "{\"plan\":$P,\"lint\":$S}" '[]'
expect "the switch's sentence is printed" 0 "gate: virtual Macs off by the input virtual-macs"
[ "$(cat "$dir/summary")" = "Virtual Macs: off by the input virtual-macs" ] || fail "the summary holds: $(cat "$dir/summary" 2>/dev/null)"
echo "ok: and written to the summary"
judge "{\"plan\":$S,\"lint\":$S}" '[]'
absent "a plan with no switch says nothing of it" "virtual Macs"

# ── a chain of draws ──────────────────────────────────────────────────
cat > "$dir/table.json" <<'EOF'
{"jobs": [
  {"id": "lint", "class": "base", "waits_for": []},
  {"id": "d-1", "class": "base", "waits_for": [], "draw": {"chain": "d-1", "k": 1, "of": 3}},
  {"id": "d-2", "class": "base", "waits_for": ["d-1"], "draw": {"chain": "d-1", "k": 2, "of": 3}},
  {"id": "d-3", "class": "base", "waits_for": ["d-2"], "draw": {"chain": "d-1", "k": 3, "of": 3}},
  {"id": "rows-base", "class": "base", "waits_for": []},
  {"id": "rows-pairwise", "class": "pairwise", "waits_for": ["rows-base", "d-1", "d-2", "d-3"]}
]}
EOF
# draw <result> [<gave_back> [<found>]]
draw() { jq -n --arg r "$1" --arg g "${2:-}" --arg f "${3:-}" '{result: $r} + (if $g == "" then {} else {outputs: {gave_back: $g, found: $f}} end)'; }
# chain <d-1> <d-2> <d-3> <plan's jobs>
chain() { judge "{\"plan\":$S,\"d-1\":$1,\"d-2\":$2,\"d-3\":$3}" "$4"; }
ALL='["d-1","d-2","d-3"]'

chain "$(draw success false "EPYC 9V45")" "$(draw skipped)" "$(draw skipped)" "$ALL"
expect "the first draw ran the row, the rest are skipped" 0 "gate: draw 1 of 3 ran d-1; found: EPYC 9V45"
chain "$(draw success true a)" "$(draw success true "a, b")" "$(draw success false "a, b, c")" "$ALL"
expect "two draws gave their runner back and the third ran the row" 0 "gate: draw 3 of 3 ran d-1; found: a, b, c"
chain "$(draw success true a)" "$(draw skipped)" "$(draw skipped)" "$ALL"
expect "a draw skipped after one gave its runner back is red" 1 "needed job d-2 is skipped, but the draw before it gave its runner back"
chain "$(draw success false a)" "$(draw success false b)" "$(draw skipped)" "$ALL"
expect "a second draw that ran after the row ran is red" 1 "needed job d-2 is success, but an earlier draw already ended the chain"
chain "$(draw success true a)" "$(draw success true b)" "$(draw success true c)" "$ALL"
expect "a chain in which every draw gave back is red" 1 "needed job d-1 is a chain in which no draw ran the row"
chain "$(draw cancelled true a)" "$(draw skipped)" "$(draw skipped)" "$ALL"
expect "a cancelled draw is red although it hands out outputs" 1 "needed job d-1 is cancelled, but the plan lists it"
chain "$(draw success true a)" "$(draw failure false "a, b")" "$(draw skipped)" "$ALL"
expect "a draw that failed is red" 1 "needed job d-2 is failure, but the plan lists it"
chain "$(draw skipped)" "$(draw skipped)" "$(draw skipped)" '[]'
expect "a chain the plan does not list is skipped whole" 0 -
chain "$S" "$(draw skipped)" "$(draw skipped)" "$ALL"
expect "a draw that succeeded and hands out no gave_back is red, and the output and the id are named" 1 "needed job d-1 succeeded and does not say whether it ran the row or gave its runner back (its output gave_back is '', not true or false): the step that runs actions/row in the row_steps file needs id: row"
chain "$(draw success yes a)" "$(draw skipped)" "$(draw skipped)" "$ALL"
expect "a gave_back that is neither true nor false is red" 1 "its output gave_back is 'yes', not true or false"
chain "$(draw success true a)" "$S" "$(draw skipped)" "$ALL"
expect "so is a later draw that says nothing after one gave its runner back" 1 "needed job d-2 succeeded and does not say"
judge "{\"plan\":$S}" "$ALL"
expect "a chain the plan lists and the gate does not need is red" 1 "needed job d-1 is , but the plan lists it"
chain "$(draw success false a)" "$(draw skipped)" "$(draw skipped)" '[]'
expect "a draw of a chain the plan does not list that ran is red" 1 "it ran outside the plan"
judge "{\"plan\":$S,\"rows-base\":$S,\"d-1\":$(draw success false a),\"d-2\":$(draw skipped),\"d-3\":$(draw skipped),\"rows-pairwise\":$K}" '["rows-base","d-1","d-2","d-3","rows-pairwise"]'
expect "a class that waits for a chain may not be skipped when the draws it did not need are" 1 "needed job rows-pairwise is skipped, but the plan lists it and every job it waits for succeeded"
judge "{\"plan\":$S,\"rows-base\":$F,\"d-1\":$(draw success false a),\"d-2\":$(draw skipped),\"d-3\":$(draw skipped),\"rows-pairwise\":$K}" '["rows-base","d-1","d-2","d-3","rows-pairwise"]'
absent "and it may when a job it waits for failed" "needed job rows-pairwise"

echo "judge_test: all cases pass"
