#!/usr/bin/env bash
# Logs oras in to the registry with the workflow token.
#
# The oci-cache capability's login step. The token arrives by the TOKEN
# environment variable and goes to `oras login --password-stdin`: it is never
# an argument of any command and is never printed.
#
# Usage: REGISTRY=<host> ACTOR=<user> TOKEN=<token> login.sh
# The offline test (login_test.sh) puts a stub `oras` first on PATH.
set -euo pipefail

printf '%s' "$TOKEN" | oras login "$REGISTRY" --username "$ACTOR" --password-stdin >/dev/null
echo "logged in to $REGISTRY as $ACTOR"
