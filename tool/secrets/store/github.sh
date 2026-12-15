#!/usr/bin/env bash
# shellcheck shell=bash
# The GitHub Actions secret store, through the gh CLI, for the repository gh finds
# in the checkout. It is write-only: a value is never read back. Called as:
#   github.sh set <env> <NAME>     value on stdin
#   github.sh rm <env> <NAME>
#   github.sh list <env>           one line per name: NAME<TAB>updatedAt
# An empty <env> is the repository's own secrets, not an environment's.
set -euo pipefail

# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../ci/wait_lib.sh
. "$(dirname "$0")/../../ci/wait_lib.sh"

bound="${CI_SECRETS_BOUND_SECONDS:?run this adapter through the secrets tool}"
export BOUNDED_SUBJECT="gh"
command="${1:-}"
env_name="${2:-}"
name="${3:-}"

env_flag=()
if [ -n "$env_name" ]; then
  env_flag=(--env "$env_name")
fi

# set_secret <NAME> <env>: the value comes from descriptor 3. bounded starts its
# command with stdin from /dev/null, so an explicit redirection is the only way to
# pass the value on.
set_secret() {
  if [ -n "$2" ]; then
    gh secret set "$1" --env "$2" <&3 >/dev/null
  else
    gh secret set "$1" <&3 >/dev/null
  fi
}

case "$command" in
  set)
    exec 3<&0
    bounded "$bound" set_secret "$name" "$env_name"
    ;;
  rm)
    names="$(bounded "$bound" gh secret list ${env_flag[@]+"${env_flag[@]}"} --json name)"
    present="$(python3 -c '
import json, sys
print(any(item["name"] == sys.argv[1] for item in json.loads(sys.stdin.read())))
' "$name" <<<"$names")"
    if [ "$present" = "True" ]; then
      bounded "$bound" gh secret delete "$name" ${env_flag[@]+"${env_flag[@]}"} >/dev/null
    fi
    ;;
  list)
    bounded "$bound" gh secret list ${env_flag[@]+"${env_flag[@]}"} --json name,updatedAt | python3 -c '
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
