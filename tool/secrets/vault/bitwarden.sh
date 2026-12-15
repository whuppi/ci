#!/usr/bin/env bash
# shellcheck shell=bash
# The Bitwarden Secrets Manager vault, through the bws CLI (written against bws
# 2.0.0). The developer's server, project and token command live in their own
# settings file, outside every repository: ${XDG_CONFIG_HOME:-$HOME/.config}/ci-secrets/settings,
# with the lines
#   bitwarden_server=<server URL>
#   bitwarden_project=<project ID, or the project's name>
#   token_command=<a command that prints the access token>
# The token reaches bws in BWS_ACCESS_TOKEN, never in an argument. Called as:
#   bitwarden.sh get <key> | list <prefix> | set <key> | rm <key>
# The key is <repository>/<env>/<NAME> or <repository>/<NAME>. The value of set
# comes on stdin and goes to bws as an argument; docs/SECRETS.md says why.
set -euo pipefail

# shellcheck source-path=SCRIPTDIR
# shellcheck source=../../ci/wait_lib.sh
. "$(dirname "$0")/../../ci/wait_lib.sh"

bound="${CI_SECRETS_BOUND_SECONDS:?run this adapter through the secrets tool}"
export BOUNDED_SUBJECT="bws"
settings="${XDG_CONFIG_HOME:-$HOME/.config}/ci-secrets/settings"
command="${1:-}"
key="${2:-}"
uuid_re='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'

# setting <name>: the value of the settings file's line <name>=, or a failure that
# names the file and the line.
setting() {
  local value="" line found=0
  if [ ! -f "$settings" ]; then
    echo "bitwarden: no settings file at $settings; add bitwarden_server=, bitwarden_project= and token_command= lines" >&2
    exit 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "$1="*) value="${line#"$1="}"; found=1 ;;
    esac
  done < "$settings"
  if [ "$found" -ne 1 ]; then
    echo "bitwarden: $settings has no $1= line; add one" >&2
    exit 1
  fi
  printf '%s' "$value"
}

# ids_for <key>: the ID of each secret whose key is <key>, one per line.
ids_for() {
  python3 -c '
import json, sys
for item in json.loads(sys.stdin.read()):
    if item["key"] == sys.argv[1]:
        print(item["id"])
' "$1" <<<"$json"
}

server="$(setting bitwarden_server)"
project_setting="$(setting bitwarden_project)"
token_command="$(setting token_command)"
BWS_ACCESS_TOKEN="$(bounded "$bound" bash -c "$token_command")"
[ -n "$BWS_ACCESS_TOKEN" ] || { echo "bitwarden: token_command in $settings printed no token" >&2; exit 1; }
export BWS_ACCESS_TOKEN

# The project is an ID; a name is resolved to the one project of that name, and the
# adapter refuses when there is none or more than one.
if [[ "$project_setting" =~ $uuid_re ]]; then
  project="$project_setting"
else
  projects="$(bounded "$bound" bws --server-url "$server" project list)"
  project="$(python3 -c '
import json, sys
name = sys.argv[1]
found = [item["id"] for item in json.loads(sys.stdin.read()) if item.get("name") == name]
if len(found) != 1:
    sys.stderr.write("bitwarden: %d projects are named %s; bitwarden_project= must name one project, or give its ID\n" % (len(found), name))
    sys.exit(1)
print(found[0])
' "$project_setting" <<<"$projects")"
fi

json="$(bounded "$bound" bws --server-url "$server" secret list "$project")"

case "$command" in
  get)
    python3 -c '
import json, sys
match = [item for item in json.loads(sys.stdin.read()) if item["key"] == sys.argv[1]]
if not match:
    sys.stderr.write("bitwarden: no secret named %s\n" % sys.argv[1])
    sys.exit(1)
sys.stdout.write(match[0]["value"])
' "$key" <<<"$json"
    ;;
  list)
    python3 -c '
import json, sys
for item in json.loads(sys.stdin.read()):
    if item["key"].startswith(sys.argv[1]):
        print("%s\t%s" % (item["key"], item.get("revisionDate", "")))
' "$key" <<<"$json"
    ;;
  set)
    value="$(cat; printf x)"
    value="${value%x}"
    id="$(ids_for "$key" | sed -n 1p)"
    if [ -n "$id" ]; then
      bounded "$bound" bws --server-url "$server" secret edit --value "$value" "$id" >/dev/null
    else
      bounded "$bound" bws --server-url "$server" secret create "$key" "$value" "$project" >/dev/null
    fi
    ;;
  rm)
    while IFS= read -r id; do
      [ -n "$id" ] || continue
      bounded "$bound" bws --server-url "$server" secret delete "$id" >/dev/null
    done <<<"$(ids_for "$key")"
    ;;
  *)
    echo "bitwarden: unknown command '$command'; it is get, list, set or rm" >&2
    exit 2
    ;;
esac
