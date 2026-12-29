#!/usr/bin/env bash
# Prints the version whose release starts when this pull request is merged, or nothing.
#
# It asks the release tool itself: `release.sh --gate` with the range the merge will
# be, from the base branch's tip to the checked-out merge result. The release workflow
# asks the same of the push, so the plan and the release cannot disagree.
#
# The plan job has a shallow checkout of the merge result, so the base branch's tip
# is fetched, and the tags, whose commits alone are needed. An answer that cannot be had
# (a fetch that fails or ends at the limit, a changelog the tool cannot read) exits 1:
# never a no.
#
# Env: BASE_REF    the pull request's target branch
#      REPOSITORY  owner/name
#      GH_TOKEN    read by gh, which signs git in to a private repository
#      PLAN_FETCH_LIMIT  the seconds each fetch may take (default 60)
# Runs in the checkout of the pull request.
#
# Usage: BASE_REF=dev REPOSITORY=owner/name starts_release.sh
: "${PLAN_FETCH_LIMIT:=60}"   # fetching the base branch's tip, or the tags
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../tool/ci/capability_lib.sh"
export BOUNDED_SUBJECT=plan

base="${BASE_REF:?BASE_REF names no branch}"

# A full clone stays full: a depth would cut its history.
depth=()
if [ "$(git rev-parse --is-shallow-repository)" = true ]; then depth=(--depth=1); fi
fetch() {
  local auth=()
  # The checkout keeps no token (persist-credentials: false).
  if [ -n "${GH_TOKEN:-}" ]; then auth=(-c credential.helper= -c 'credential.helper=!gh auth git-credential'); fi
  bounded "$PLAN_FETCH_LIMIT" git ${auth[@]+"${auth[@]}"} fetch --quiet --no-tags ${depth[@]+"${depth[@]}"} "$@" >&2
}

fetch origin "refs/heads/$base"
before="$(git rev-parse --verify --quiet 'FETCH_HEAD^{commit}')"
fetch --filter=tree:0 origin '+refs/tags/*:refs/tags/*'

# The tool prints each answer as `  output: <key>=<value>`, beside what it tells a reader.
said="$(BRANCH="$base" BEFORE="$before" AFTER=HEAD GITHUB_REPOSITORY="$REPOSITORY" \
  bash "$here/../../tool/ci/release.sh" --gate)"
echo "$said" >&2
answer() { sed -n "s/^  output: $1=//p" <<< "$said" | tail -n 1; }
case "$(answer should_run)" in
  true) answer version ;;
  false) ;;
  *) echo "::error::plan: release.sh --gate gave no answer" >&2; exit 1 ;;
esac
