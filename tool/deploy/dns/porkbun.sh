#!/usr/bin/env bash
# Sets one DNS record at Porkbun: it deletes the records of that name and type, then creates the new one.
# Usage: porkbun.sh upsert <name> <type> <value>, with DEPLOY_SECRETS_FILE set to the deploy-time secrets file.
# The keys are read from its porkbun object (apikey, secretapikey) and never printed or put on a command line.
set -eo pipefail

# Limits and shapes, read here and nowhere else.
API="https://api.porkbun.com/api/json/v3/dns"
TIMEOUT=30
TTL=600
NAME_RE='^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$'
TYPE_RE='^(A|AAAA|CNAME|TXT)$'

[ "$#" -eq 4 ] && [ "$1" = upsert ] || { echo "usage: porkbun.sh upsert <name> <type> <value>" >&2; exit 2; }
name="$2"
type="$3"
value="$4"
[[ "$name" =~ $NAME_RE ]] || { echo "porkbun.sh: the name must be a subdomain, e.g. app.example.com: $name" >&2; exit 2; }
[[ "$type" =~ $TYPE_RE ]] || { echo "porkbun.sh: unsupported record type: $type" >&2; exit 2; }
[ -n "$value" ] || { echo "porkbun.sh: the value is empty" >&2; exit 2; }
[ -f "${DEPLOY_SECRETS_FILE:-}" ] || { echo "porkbun.sh: DEPLOY_SECRETS_FILE is not a file" >&2; exit 2; }

sub="${name%%.*}"
root="${name#*.}"
api_key="$(jq -r '.porkbun.apikey // empty' "$DEPLOY_SECRETS_FILE")"
secret_key="$(jq -r '.porkbun.secretapikey // empty' "$DEPLOY_SECRETS_FILE")"
[ -n "$api_key" ] && [ -n "$secret_key" ] \
  || { echo "porkbun.sh: porkbun.apikey and porkbun.secretapikey must be set in $DEPLOY_SECRETS_FILE" >&2; exit 2; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
jq -n --arg k "$api_key" --arg s "$secret_key" '{apikey: $k, secretapikey: $s}' > "$work/auth.json"
jq -n --arg k "$api_key" --arg s "$secret_key" --arg n "$sub" --arg t "$type" --arg c "$value" --arg l "$TTL" \
  '{apikey: $k, secretapikey: $s, name: $n, type: $t, content: $c, ttl: $l}' > "$work/create.json"

curl -s --max-time "$TIMEOUT" -X POST "$API/deleteByNameType/$root/$type/$sub" \
  -H "Content-Type: application/json" -d @"$work/auth.json" > /dev/null 2>&1 || true

curl -s --max-time "$TIMEOUT" -X POST "$API/create/$root" \
  -H "Content-Type: application/json" -d @"$work/create.json" -o "$work/response.json"

status="$(jq -r '.status // empty' "$work/response.json")"
if [ "$status" != SUCCESS ]; then
  echo "porkbun.sh: the record was not created: $(cat "$work/response.json")" >&2
  exit 1
fi
