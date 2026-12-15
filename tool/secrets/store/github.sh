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
# the environment is read: one that is missing is created with a PUT, and one that
# exists is left alone, since a PUT may rewrite its protection rules.
set -euo pipefail

# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../ci/wait_lib.sh
. "$(dirname "$0")/../../ci/wait_lib.sh"

bound="${CI_SECRETS_BOUND_SECONDS:?run this adapter through the secrets tool}"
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

# ensure_environment <env>: reads the environment. 200 leaves it as it is; 404 creates
# it with a PUT; any other answer fails the adapter, naming the status.
ensure_environment() {
  local out status=0 code
  out="$(bounded "$bound" gh api -i "repos/{owner}/{repo}/environments/$1" 2>/dev/null)" || status=$?
  code=""
  read -r _ code _ <<<"${out%%$'\n'*}" || true
  case "$code" in
    200) ;;
    404) bounded "$bound" gh api "repos/{owner}/{repo}/environments/$1" -X PUT >/dev/null ;;
    *)
      echo "github store: reading environment $1 answered ${code:-no HTTP status} (exit $status); it is not created" >&2
      exit 1
      ;;
  esac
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
