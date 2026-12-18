#!/usr/bin/env bash
# Tests: actions/row-setup/action.yml actions/row-run/action.yml actions/row/action.yml actions/capabilities/pods-cache/action.yml actions/capabilities/registry-cache/action.yml .github/row-steps.yml .github/workflows/checks.yml
# Proves a restore rerun at attempt 3 after a save at attempt 1 still asks the
# exact key that save wrote, for every save/restore pair of the self-check rows.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# registry-cache: GHCR tags can be overwritten by a later save, so the fresh
# key salts with the run id only; attempt 3 asks what attempt 1 wrote.
setup_key="$(grep -F 'key: ${{ runner.os }}-${{ runner.arch }}-${{ steps.row.outputs.registry-cache }}' "$here/actions/row-setup/action.yml" || true)"
run_key="$(grep -F 'key: ${{ runner.os }}-${{ runner.arch }}-${{ steps.row.outputs.registry-cache }}' "$here/actions/row-run/action.yml" || true)"
[ -n "$setup_key" ] || fail "registry-cache: row-setup has no registry-cache key line"
[ -n "$run_key" ] || fail "registry-cache: row-run has no registry-cache key line"
[ "$setup_key" = "$run_key" ] || fail "registry-cache: restore and save keys differ: $setup_key vs $run_key"
case "$setup_key" in
  *github.run_attempt*) fail "registry-cache: the key salts with the attempt, so a restore at attempt 3 asks another key than a save at attempt 1 wrote" ;;
esac
case "$setup_key" in
  *github.run_id*) ;;
  *) fail "registry-cache: the fresh key does not name the run id" ;;
esac
ok "registry-cache: a restore at attempt 3 asks the key a save at attempt 1 wrote (run id only)"

# pods-cache: actions/cache keys are immutable, so the save key keeps the
# attempt and the restore stage takes the exact key the save stage reported
# through the job output and needs.
grep -F "inputs.key != '' && inputs.key" "$here/actions/capabilities/pods-cache/action.yml" > /dev/null \
  || fail "pods-cache: the action has no exact key input"
grep -F "format('-{0}-{1}', github.run_id, github.run_attempt)" "$here/actions/capabilities/pods-cache/action.yml" > /dev/null \
  || fail "pods-cache: the fresh save key no longer salts with run id and attempt"
grep -F 'key: ${{ steps.row.outputs.stage-key }}' "$here/actions/row-setup/action.yml" > /dev/null \
  || fail "pods-cache: row-setup does not pass the saved stage key to the capability"
grep -F 'stage-key:' "$here/actions/row/action.yml" > /dev/null \
  || fail "pods-cache: actions/row does not output the saved stage key"
grep -F 'id: row' "$here/.github/row-steps.yml" > /dev/null \
  || fail "pods-cache: the row step has no id for a job output"
grep -F 'stage-key: ${{ steps.row.outputs.stage-key }}' "$here/.github/workflows/checks.yml" > /dev/null \
  || fail "pods-cache: the save job does not output its stage key"
grep -F 'stage-key: "${{ needs.rows-base-stage-save.outputs.stage-key }}"' "$here/.github/workflows/checks.yml" > /dev/null \
  || fail "pods-cache: the restore row does not read the save job's stage key through needs"
[ "$(grep -c 'stage-key' "$here/.github/workflows/checks.yml")" = 2 ] \
  || fail "only the pods-cache save output and restore row may name stage-key: $(grep -n 'stage-key' "$here/.github/workflows/checks.yml")"
grep -F 'stage-key' "$here/.github/workflows/checks.yml" | grep -F 'Registry cache' > /dev/null \
  && fail "a one-row registry stage pair carries stage-key, whose save reports no key"
ok "pods-cache: the restore at attempt 3 uses the exact key the save job reported at attempt 1"
ok "registry-cache: no one-row registry stage pair carries stage-key"

echo "cache_keys_test: all cases pass"
