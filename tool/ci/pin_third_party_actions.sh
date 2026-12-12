#!/usr/bin/env bash
# Pins every third-party action of .github to its latest SHA with pinact.
#
# Dependabot never reads `uses:` inside a composite action.yml
# (dependabot-core#6704), so this owns the third-party refs of workflows AND
# composites in one sweep. whuppi/ci refs are excluded — the sweep of
# sweep_ci_refs.sh keeps them as version tags. The Go module path carries the
# major version, so it is derived from the pin: a major bump cannot leave the
# path pointing at the old module while the tag names the new one. Files
# pinact rewrote are staged, so the pull request step adds exactly them.
#
# Reads PINACT_VERSION from tool/versions.env two folders above this script.
# Env: GITHUB_TOKEN is read by pinact for its tag-to-SHA lookups
# Runs in the consumer repository (current directory).
#
# Usage: pin_third_party_actions.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
# One value is needed; read it instead of executing the pin file.
PINACT_VERSION=$(sed -n 's/^PINACT_VERSION="\(.*\)"$/\1/p' "$here/../versions.env")
[ -n "$PINACT_VERSION" ] || { echo "PINACT_VERSION missing from versions.env" >&2; exit 1; }
go install "github.com/suzuki-shunsuke/pinact/v${PINACT_VERSION%%.*}/cmd/pinact@v$PINACT_VERSION"
PATH="$(go env GOPATH)/bin:$PATH"
targets=()
while IFS= read -r f; do targets+=("$f"); done \
  < <(find .github/workflows .github/actions \( -name '*.yml' -o -name '*.yaml' \) 2> /dev/null || true)
if [ ${#targets[@]} -eq 0 ]; then
  echo "No workflow/composite files — nothing to pin."
else
  pinact run --update --exclude '^whuppi/ci/' "${targets[@]}"
fi
# Stage any file pinact rewrote (workflows or composites).
while IFS= read -r f; do
  [ -n "$f" ] || continue
  git add -- "$f"
done < <(git diff --name-only -- '.github/workflows' '.github/actions' 2> /dev/null || true)
