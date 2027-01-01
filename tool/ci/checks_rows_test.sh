#!/usr/bin/env bash
# Tests: .github/workflows/checks.yml tool/row_keys.txt
# Feeds every row of the generated checks.yml matrices through resolve_row.sh,
# with the row keys file, so a value the runner would refuse fails here first.
# A needs.<job>.outputs.<name> expression in a row becomes the value the job
# declares, or null when the job declares no such output. A row that a virtual Mac may
# run holds expressions on the runner the plan picked; it is fed twice, with the switch on
# (the expression's first value) and off (its second).
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
checks="$here/.github/workflows/checks.yml"
keys="$here/tool/row_keys.txt"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

command -v yq >/dev/null 2>&1 || fail "yq is required to read the workflow matrices"

yq -o=json -I=0 '.jobs | to_entries | map(select(.value.strategy.matrix.include != null)) | .[].value.strategy.matrix.include[]' "$checks" > "$dir/rows.jsonl"
outputs="$(yq -o=json -I=0 '[.jobs | to_entries[] | {"key": .key, "value": (.value.outputs // {})}] | from_entries' "$checks")"

count=0
while IFS= read -r row; do
  [ -n "$row" ] || continue
  for mode in on off; do
  resolved="$(jq -c --argjson outputs "$outputs" --arg mode "$mode" '
    def literal: if startswith("\u0027") then .[1:-1] elif . == "true" then true elif . == "false" then false else tonumber end;
    def resolve:
      if type == "string" then
        if test("^\\$\\{\\{ needs\\.[A-Za-z0-9_-]+\\.outputs\\.[A-Za-z0-9_-]+ \\}\\}$") then
          capture("^\\$\\{\\{ needs\\.(?<job>[A-Za-z0-9_-]+)\\.outputs\\.(?<out>[A-Za-z0-9_-]+) \\}\\}$") as $m
          | if (($outputs[$m.job] // {}) | has($m.out)) then "output-\($m.out)" else null end
        elif test("^\\$\\{\\{ fromJSON\\(needs\\.[^)]*\\)\\[[^\\]]*\\] == [^ ]+ && [^ ]+ \\|\\| [^ ]+ \\}\\}$") then
          capture("&& (?<on>[^ ]+) \\|\\| (?<off>[^ ]+) \\}\\}$") | .[$mode] | literal
        else . end
      elif type == "object" then with_entries(.value |= resolve)
      elif type == "array" then map(resolve)
      else . end;
    resolve
  ' <<< "$row")"
  : > "$dir/out"
  status=0
  env -i PATH="$PATH" INPUTS_ROW="$resolved" INPUTS_ROW_EXTRA_KEYS='' GITHUB_OUTPUT="$dir/out" \
    bash "$here/tool/ci/resolve_row.sh" "$keys" > "$dir/stdout" 2> "$dir/stderr" || status=$?
  if [ "$status" != 0 ]; then
    fail "generated matrix row '$(jq -r '.name // "?"' <<< "$row")' fails resolve_row: $(cat "$dir/stderr")"
  fi
  done
  count=$((count + 1))
done < "$dir/rows.jsonl"
[ "$count" -gt 0 ] || fail "no generated matrix rows were found in $checks"
ok "every generated matrix row ($count) passes resolve_row with the row keys file"

echo "checks_rows_test: all cases pass"
