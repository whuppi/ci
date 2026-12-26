#!/usr/bin/env bash
# The required status checks a repository's pull requests must pass, computed
# from its tree, one name a line, sorted, each printed once: every job named
# `gate: …` in a workflow that runs on pull_request. A repository has one such
# gate (its checks workflow), so its one required check is that gate. The jobs a
# gate judges, the reusable pr-checks.yml's among them, are its needs, so a
# failure in any of them fails the gate and no caller's job name is required.
#
# Usage: required_checks.sh [root]   (default root: the current directory)
# Needs yq and jq.
set -euo pipefail

root="${1:-.}"
[ -d "$root" ] && [ -r "$root" ] || { echo "required_checks: no such folder: $root" >&2; exit 2; }
command -v yq > /dev/null 2>&1 || { echo "required_checks: yq is required to read the workflows" >&2; exit 1; }

expected=""
for wf in "$root"/.github/workflows/*.yml; do
  [ -f "$wf" ] || continue  # passes: a pattern that matched no workflow
  json="$(yq -o=json '.' "$wf")"
  if ! jq -e '(.on // {}) | if type == "object" then has("pull_request") elif type == "array" then index("pull_request") != null else . == "pull_request" end' <<< "$json" > /dev/null; then
    continue
  fi
  expected="$expected$(jq -r '(.jobs // {}) | to_entries[] | (.value.name // .key) | select(startswith("gate: "))' <<< "$json")"$'\n'
done

printf '%s' "$expected" | sed '/^$/d' | LC_ALL=C sort -u
