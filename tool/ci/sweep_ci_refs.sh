#!/usr/bin/env bash
# Sweeps every versioned whuppi/ci action ref in .github to the latest release.
#
# A repository that pins whuppi/ci must keep all its refs on one version, or the
# pin splits and one file runs internals of another release. @main refs carry
# no version and are left untouched. The new tag is checked to be an exact
# vN.N.N before it reaches the rewrite: it is interpolated into a sed, and a
# crafted release name would otherwise become sed injection. Files the sweep
# rewrites are staged, so the pull request step adds exactly them.
#
# When the pin moves, the package's tool/ci_tool.sh, the one file of whuppi/ci
# a package commits, is replaced with the copy in the tree of the new tag, in the
# same change, so check_ci_tool.sh is green on the pull request. The copy is
# taken before any ref is rewritten: a tag whose tree cannot be had fails the
# sweep, and the pin does not move. A package without the file gets none.
#
# Env: GH_TOKEN is read by gh
#      CI_TOOL_URL  the repository the tag's tree is fetched from
#                   (default https://github.com/whuppi/ci.git)
# Runs in the repository (current directory); .github is its folder.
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
  moved=""
  if grep -rhE 'whuppi/ci/[^@[:space:]]*@v[0-9.]+' .github | grep -vE "@${latest//./\\.}([^0-9.]|$)" > /dev/null; then moved=1; fi
  fetched=""
  if [ -n "$moved" ] && [ -f tool/ci_tool.sh ]; then
    fetched="$(mktemp -d)"
    trap 'rm -rf "${fetched:?}"' EXIT
    url="${CI_TOOL_URL:-https://github.com/whuppi/ci.git}"
    git init -q "$fetched/repo"
    git -C "$fetched/repo" fetch -q --depth 1 "$url" "refs/tags/$latest" \
      || { echo "::error::cannot have the tree of $latest from $url, so the pin does not move" >&2; exit 1; }
    git -C "$fetched/repo" show 'FETCH_HEAD:tool/ci_tool.sh' > "$fetched/ci_tool.sh" \
      || { echo "::error::$latest holds no tool/ci_tool.sh, so the pin does not move" >&2; exit 1; }
  fi
  for f in "${files[@]}"; do
    sed -i.bak -E "s#(whuppi/ci/[^@[:space:]]*)@v[0-9.]+#\1@${latest}#g" "$f"
    rm -f "$f.bak"
    git add -- "$f"
  done
  echo "swept ${#files[@]} whuppi/ci ref file(s) → $latest"
  if [ -n "$fetched" ]; then
    cat "$fetched/ci_tool.sh" > tool/ci_tool.sh
    git add -- tool/ci_tool.sh
    echo "copied tool/ci_tool.sh of $latest"
  elif [ -n "$moved" ]; then
    echo "no tool/ci_tool.sh here: this package has not adopted the tools, so none is made"
  fi
fi
