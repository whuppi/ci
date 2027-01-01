#!/usr/bin/env bash
# shellcheck shell=bash
# The GitHub Actions secret store, through the gh CLI, for the repository gh finds
# in the checkout. It is write-only: a value is never read back. Called as:
#   github.sh set <env> <NAME>     value on stdin
#   github.sh rm <env> <NAME>
#   github.sh list <env>           one line per name: NAME<TAB>updatedAt
# An empty <env> is the repository's own secrets, not an environment's. The scope
# org is the organisation's secrets of the owner of the origin remote, set for every
# repository of that owner (visibility all). Before a secret of an environment is set,
# the environment must hold the rules .github/reviews.yml states
# (tool/ci/check_environments.sh): a missing one is created with them, and one that
# differs, or that the file does not state, takes no secret.
set -euo pipefail

# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../ci/wait_lib.sh
. "$(dirname "$0")/../../ci/wait_lib.sh"

bound="${CI_SECRETS_BOUND_SECONDS:?run this adapter through the secrets tool}"
ci_dir="$(cd "$(dirname "$0")/../../ci" && pwd)"
export BOUNDED_SUBJECT="gh"
command="${1:-}"
env_name="${2:-}"
name="${3:-}"

# owner_of_origin: the owner in the origin remote, the part before the repository's
# name, in either an scp-style or a URL remote.
owner_of_origin() {
  local path owner_path
  path="$(git remote get-url origin)"
  path="${path%.git}"
  path="${path%/}"
  owner_path="${path%/*}"
  printf '%s\n' "${owner_path##*[:/]}"
}

scope=()
visibility=()
case "$env_name" in
  "") ;;
  org)
    owner="$(owner_of_origin)"
    scope=(--org "$owner")
    visibility=(--visibility all)
    ;;
  *) scope=(--env "$env_name") ;;
esac

# ensure_environment <env>: the environment holds the rules .github/reviews.yml
# states, or nothing is put in it. A missing one is created with the calls
# print_environments.sh prints, so it is never bare; any other answer than 200
# and 404 fails the adapter, naming the status.
ensure_environment() {
  local out status=0 code root calls line
  root="$(git rev-parse --show-toplevel)"
  out="$(bounded "$bound" gh api -i "repos/{owner}/{repo}/environments/$1" 2>/dev/null)" || status=$?
  code=""
  read -r _ code _ <<<"${out%%$'\n'*}" || true
  case "$code" in
    200) ;;
    404)
      calls="$(bash "$ci_dir/print_environments.sh" --only "$1" "$root")"
      while IFS= read -r line; do
        bounded "$bound" bash -c "$line" > /dev/null || {
          echo "github store: environment $1 could not be created with its stated rules; nothing is set in it (GitHub's free plan makes no environment in a private repository: keep such a secret as a repository secret, environments= empty, docs/SECRETS.md)" >&2
          exit 1
        }
      done <<<"$calls"
      ;;
    *)
      echo "github store: reading environment $1 answered ${code:-no HTTP status} (exit $status); it is not created" >&2
      exit 1
      ;;
  esac
  REPOSITORY='{owner}/{repo}' bash "$ci_dir/check_environments.sh" --only "$1" --exists "$root" >&2 || {
    echo "github store: environment $1 is not as .github/reviews.yml states it; no secret is set in it" >&2
    exit 1
  }
}

# set_secret <NAME>: the value comes from descriptor 3. bounded starts its command
# with stdin from /dev/null, so an explicit redirection is the only way to pass the
# value on.
set_secret() {
  gh secret set "$1" ${scope[@]+"${scope[@]}"} ${visibility[@]+"${visibility[@]}"} <&3 >/dev/null
}

case "$command" in
  set)
    exec 3<&0
    if [ -n "$env_name" ] && [ "$env_name" != org ]; then
      ensure_environment "$env_name"
    fi
    bounded "$bound" set_secret "$name"
    ;;
  rm)
    names="$(bounded "$bound" gh secret list ${scope[@]+"${scope[@]}"} --json name)"
    present="$(python3 -c '
import json, sys
print(any(item["name"] == sys.argv[1] for item in json.loads(sys.stdin.read())))
' "$name" <<<"$names")"
    if [ "$present" = "True" ]; then
      bounded "$bound" gh secret delete "$name" ${scope[@]+"${scope[@]}"} >/dev/null
    fi
    ;;
  list)
    bounded "$bound" gh secret list ${scope[@]+"${scope[@]}"} --json name,updatedAt | python3 -c '
import json, sys
for item in json.load(sys.stdin):
    print("%s\t%s" % (item["name"], item["updatedAt"]))
'
    ;;
  *)
    echo "github store: unknown command '$command'; it is set, rm or list" >&2
    exit 2
    ;;
esac
