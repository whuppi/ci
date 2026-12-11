#!/usr/bin/env bash
# Logs oras in to the registry with the workflow token.
#
# The registry-cache capability's login step. The token arrives by the TOKEN
# environment variable and goes to `oras login --password-stdin`: it is never
# an argument of any command and is never printed.
# The offline test (login_registry_test.sh) puts a stub `oras` first on PATH.
#
# Usage: INPUTS_REGISTRY=<host> ACTOR=<user> TOKEN=<token> login_registry.sh
set -euo pipefail

printf '%s' "$TOKEN" | oras login "$INPUTS_REGISTRY" --username "$ACTOR" --password-stdin >/dev/null
echo "logged in to $INPUTS_REGISTRY as $ACTOR"
