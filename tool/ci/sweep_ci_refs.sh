#!/usr/bin/env bash
# Sweeps every versioned whuppi/ci action ref in .github to the latest release.
#
# A consumer that pins whuppi/ci must keep all its refs on one version, or the
# pin splits and one file runs internals of another release. @main refs carry
# no version and are left untouched. The new tag is checked to be an exact
# vN.N.N before it reaches the rewrite: it is interpolated into a sed, and a
# crafted release name would otherwise become sed injection. Files the sweep
# rewrites are staged, so the pull request step adds exactly them.
#
# Env: GH_TOKEN is read by gh
# Runs in the consumer repository (current directory); .github is its folder.
#
# Usage: sweep_ci_refs.sh
set -euo pipefail

latest="$(gh api repos/whuppi/ci/releases/latest --jq '.tag_name' 2> /dev/null || true)"
if ! printf '%s' "$latest" | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' > /dev/null; then
  echo "::error::implausible whuppi/ci release tag: '$latest'" >&2
  exit 1
fi
files=()
while IFS= read -r f; do files+=("$f"); done \
  < <(grep -rlE 'whuppi/ci/[^@[:space:]]*@v[0-9.]+' .github || true)
if [ ${#files[@]} -eq 0 ]; then
  echo "No versioned whuppi/ci refs found — nothing to sweep."
else
  for f in "${files[@]}"; do
    sed -i.bak -E "s#(whuppi/ci/[^@[:space:]]*)@v[0-9.]+#\1@${latest}#g" "$f"
    rm -f "$f.bak"
    git add -- "$f"
  done
  echo "swept ${#files[@]} whuppi/ci ref file(s) → $latest"
fi
