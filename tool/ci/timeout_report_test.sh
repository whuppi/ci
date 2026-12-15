#!/usr/bin/env bash
# Proves tool/ci/timeout_report.sh offline: a stub gh serves fixture JSON per API
# path (applying --jq with real jq), and the workflow files at two head SHAs are
# read through the real yq. Covers the sample's query and first line, the limit
# taken from each job's slowest run's SHA, a row named as the job, an
# expression with no matching row, a hostile job name, the sort, a missing yq,
# a failed runs read, and the step summary. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
sha_a=$(printf 'a%.0s' $(seq 40))
sha_b=$(printf 'b%.0s' $(seq 40))
mkdir -p "$dir/f"

cat > "$dir/f/workflows" <<'EOF'
{"workflows":[{"id":7,"name":"Absorbed"}]}
EOF
cat > "$dir/f/runs" <<EOF
{"workflow_runs":[
 {"id":201,"created_at":"2026-12-01T10:00:00Z","head_sha":"$sha_a","path":".github/workflows/ci.yml"},
 {"id":202,"created_at":"2026-11-20T10:00:00Z","head_sha":"$sha_b","path":".github/workflows/ci.yml"},
 {"id":203,"created_at":"2026-11-10T10:00:00Z","head_sha":"$sha_a","path":".github/workflows/ci.yml"}]}
EOF
cat > "$dir/f/jobs201" <<'EOF'
{"jobs":[{"name":"lit job","conclusion":"success","started_at":"2026-12-01T10:00:00Z","completed_at":"2026-12-01T10:05:00Z"},
 {"name":"row (macos)","conclusion":"success","started_at":"2026-12-01T10:00:00Z","completed_at":"2026-12-01T10:10:00Z"},
 {"name":"failed job","conclusion":"failure","started_at":"2026-12-01T10:00:00Z","completed_at":"2026-12-01T10:01:00Z"}]}
EOF
cat > "$dir/f/jobs202" <<'EOF'
{"jobs":[{"name":"lit job","conclusion":"success","started_at":"2026-11-20T10:00:00Z","completed_at":"2026-11-20T10:12:00Z"},
 {"name":"row (macos)","conclusion":"success","started_at":"2026-11-20T10:00:00Z","completed_at":"2026-11-20T10:20:00Z"},
 {"name":"expr job","conclusion":"success","started_at":"2026-11-20T10:00:00Z","completed_at":"2026-11-20T10:01:00Z"}]}
EOF
cat > "$dir/f/jobs203" <<'EOF'
{"jobs":[{"name":"row (macos)","conclusion":"success","started_at":"2026-11-10T10:00:00Z","completed_at":"2026-11-10T10:05:00Z"},
 {"name":"expr job","conclusion":"success","started_at":"2026-11-10T10:00:00Z","completed_at":"2026-11-10T10:02:00Z"},
 {"name":"odd `$(id)` job","conclusion":"success","started_at":"2026-11-10T10:00:00Z","completed_at":"2026-11-10T10:00:30Z"}]}
EOF

# The workflow file at each SHA: the literal job's limit and the row's
# limit differ between the two, so a report that reads the wrong SHA shows it.
cat > "$dir/ci-a.yml" <<'EOF'
name: Checks
on: push
jobs:
  lit:
    name: lit job
    runs-on: ubuntu-24.04
    timeout-minutes: 20
    steps:
      - run: echo lit
  rows:
    name: ${{ matrix.name }}
    runs-on: ubuntu-24.04
    timeout-minutes: ${{ matrix.timeout_minutes }}
    strategy:
      matrix:
        include:
          - { name: "row (macos)", timeout_minutes: 30 }
          - { name: "row (linux)", timeout_minutes: 15 }
  expr:
    name: expr job
    runs-on: ubuntu-24.04
    timeout-minutes: ${{ matrix.timeout_minutes }}
    strategy:
      matrix:
        include:
          - { name: "other", timeout_minutes: 5 }
EOF
sed -e 's/timeout-minutes: 20/timeout-minutes: 25/' -e 's/timeout_minutes: 30 }/timeout_minutes: 40 }/' "$dir/ci-a.yml" > "$dir/ci-b.yml"
for s in a b; do
  sha=$(eval echo "\$sha_$s")
  printf '{"content":"%s"}' "$(base64 < "$dir/ci-$s.yml" | tr -d '\n')" > "$dir/f/content-$sha"
done

cat > "$dir/gh" <<'EOF'
#!/usr/bin/env bash
[ "$1" = api ] || exit 1
path="$2"; expr=.
shift 2
while [ $# -gt 0 ]; do [ "$1" = --jq ] && expr="$2"; shift; done
printf '%s\n' "$path" >> "$LOG"
case "$path" in
  */actions/workflows) file=workflows ;;
  */actions/workflows/7/runs*)
    [ -z "${GH_FAIL_RUNS:-}" ] || exit 1
    file=runs ;;
  */contents/*) file="content-${path##*ref=}" ;;
  */actions/runs/*/jobs*) id=${path#*/actions/runs/}; file="jobs${id%%/*}" ;;
  *) echo "stub: no fixture for $path" >&2; exit 1 ;;
esac
[ -f "$FIX/$file" ] || { echo "stub: no fixture $file" >&2; exit 1; }
jq -r "$expr" "$FIX/$file"
EOF
chmod +x "$dir/gh"

run() { GH="$dir/gh" FIX="$dir/f" LOG="$dir/log" bash "$here/timeout_report.sh" o/r Absorbed; }
# check NAME COMMAND...: runs the command; its status is the verdict.
check() { local name="$1"; shift; if "$@"; then echo "ok: $name"; else echo "FAIL: $name" >&2; cat "$dir/out" >&2; exit 1; fi; }

run > "$dir/out"
check "first line says the sample" \
  bash -c "[ \"\$(head -1 '$dir/out')\" = '\`Absorbed\`: slowest of 3 successful runs, 2026-11-10 to 2026-12-01' ]"
check "the sample is the newest page of successful runs" grep -qF 'runs?status=success&per_page=100' "$dir/log"
check "a job's limit is read at its slowest run's SHA (row, 40 from sha b)" \
  grep -qF '| `row (macos)` | 40 | [1200 s](https://github.com/o/r/actions/runs/202) | 2.00 | 2026-11-20 | 3 |' "$dir/out"
check "a literal limit is read at its slowest run's SHA (25 from sha b)" \
  grep -qF '| `lit job` | 25 | [720 s](https://github.com/o/r/actions/runs/202) | 2.08 | 2026-11-20 | 2 |' "$dir/out"
check "an expression with no matching row is printed as written, with no ratio" \
  grep -qF '| `expr job` | ${{ matrix.timeout_minutes }} | [120 s](https://github.com/o/r/actions/runs/203) |  | 2026-11-10 | 2 |' "$dir/out"
check "the hostile name is cleaned and no shell text reaches the report" \
  bash -c "! grep -qF '\$(id)' '$dir/out' && grep -qF 'odd (id) job' '$dir/out'"
check "rows sort by ratio, tightest first" bash -c "
  r=\$(grep -n 'row (macos)' '$dir/out' | cut -d: -f1)
  l=\$(grep -n 'lit job' '$dir/out' | cut -d: -f1)
  e=\$(grep -n 'expr job' '$dir/out' | cut -d: -f1)
  [ \"\$r\" -lt \"\$l\" ] && [ \"\$l\" -lt \"\$e\" ]"

YQ=no-such-yq run > "$dir/out-noyq"
check "without yq the report says so and has no limit column" bash -c "
  grep -qF 'no \`no-such-yq\` on this runner' '$dir/out-noyq' && ! grep -qF 'limit (min)' '$dir/out-noyq'"

GH_FAIL_RUNS=1 run > "$dir/out-fail"
check "a failed runs read is a line, not a failed run" grep -qF 'could not read its runs' "$dir/out-fail"

summary="$dir/summary"
GITHUB_STEP_SUMMARY="$summary" run > "$dir/out"
check "the report is written to the step summary" cmp -s "$dir/out" "$summary"

echo "timeout_report_test: all cases pass"
