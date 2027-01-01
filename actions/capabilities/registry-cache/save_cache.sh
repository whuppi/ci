#!/usr/bin/env bash
# Archives the listed paths and pushes them to the slot's tag, in pieces.
#
# The registry-cache capability's save phase. It saves only from a protected ref: a registry has
# no scope per branch, so what one run writes every run reads, and a pull request must never
# write. An exact hit on an archive younger than 7 days leaves nothing to save; an older one is
# saved again, so a slot in use never reaches the age the pruner deletes at.
#
# The archive is a tar stream cut into pieces of 1 GiB, one layer each: a piece is far under the
# registry's limits of 10 GB and 10 minutes for one layer. The tag moves when the manifest
# lands, so no reader sees half an archive.
#
# Failing to save is a warning, never a red job: the build already happened. A path that can
# hold a credential is refused by name, and that one is an error.
#
# On ghcr.io the package must be public before it holds an archive. A missing package is made
# with a few bytes, and a package that is not public gets nothing more: the warning links the
# settings page where its owner makes it public (GitHub has no API for that).
#
# REGISTRY_CACHE_PIECE_BYTES sets the size of a piece for a check of small archives.
#
# Usage: REF=<registry/package:slot> PACKAGE=<package> STATE=<file> INPUTS_PATH=<paths>
#        INPUTS_KEY=<key> REF_PROTECTED=<true|false> ACTOR=<user> TOKEN=<token>
#        GH_TOKEN=<token> RUNNER_TEMP=<folder> save_cache.sh
: "${REGISTRY_CACHE_PUSH_LIMIT:=1800}"   # seconds for one push of a whole archive: 3 GB at 2 MB/s
: "${REGISTRY_CACHE_VISIBILITY_LIMIT:=60}"   # seconds for one question to GitHub's API
: "${REGISTRY_CACHE_RETRY_PAUSE:=30}"   # seconds before the next push when a 429 names no time
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/cache_lib.sh"

fresh_seconds=$((7 * 86400))
pushes=6  # one push, and five more after a 429

if [ "$REF_PROTECTED" != true ]; then
  echo "registry-cache: this ref is not protected, so $REF is not saved"
  exit 0  # passes: only a protected ref writes, which the line above says
fi
if [ -f "$STATE" ]; then
  read -r hit age < "$STATE"
  if [ "$hit" = true ] && [ "$age" -lt "$fresh_seconds" ]; then
    echo "registry-cache: $REF holds this key and is younger than 7 days, nothing to save"
    exit 0  # passes: the slot already holds these bytes
  fi
fi

work="$(posix_path "$RUNNER_TEMP")/registry-cache-save"
rm -rf "$work"; mkdir -p "$work/config" "$work/pieces"
trap 'rm -rf "${work:?}"' EXIT
export DOCKER_CONFIG="$work/config"
export BOUNDED_SUBJECT=registry-cache
quit() {
  echo "::warning::registry-cache: $1"
  exit 0  # passes: a cache is an optimisation, and the warning names what was not saved
}
why() { sed 's/^::error:://' "$work/err" | tr '\n' ' ' | cut -c1-300; }

: > "$work/list"
while IFS= read -r p; do
  [ -n "$p" ] || continue
  case "$p" in
    *.ssh*|*credentials*|*.netrc*|*.gnupg*|*.docker/config.json*)
      echo "::error::registry-cache: refusing to archive a credential-bearing path: $p" >&2; exit 1 ;;
  esac
  # Globs are expanded here, not by tar.
  for m in $p; do
    if [ -e "$m" ]; then printf '%s\n' "$m" >> "$work/list"; fi
  done
done <<< "$(cache_patterns "$INPUTS_PATH")"
[ -s "$work/list" ] || quit "nothing to save for $REF (no listed path exists)"

# push <ref> <file:type>...: one push from the pieces folder, the token on standard input of that
# one command, so no credential is left on the machine.
push() {
  local ref="$1"
  shift
  (
    cd "$work/pieces"
    # Git Bash would rewrite a key that looks like a path.
    printf '%s' "$TOKEN" | MSYS2_ARG_CONV_EXCL='*' oras push "$ref" --username "$ACTOR" --password-stdin \
      --artifact-type application/vnd.whuppi.ci-cache.v1 \
      --annotation "org.opencontainers.image.created=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --annotation "io.whuppi.ci-cache.format=$CACHE_FORMAT" \
      --annotation "io.whuppi.ci-cache.saved=$(date +%s)" \
      --annotation "io.whuppi.ci-cache.key=$INPUTS_KEY" \
      "$@" > /dev/null
  )
}

# ask_visibility: sets visibility to public, private, internal, missing, or unknown when GitHub
# gave no answer, and settings to the page of the package's settings.
visibility=unknown
settings=""
ask_visibility() {
  local owner="${PACKAGE%%/*}" name="${PACKAGE#*/}" kind
  name="${name//\//%2F}"
  settings="https://github.com/orgs/$owner/packages/container/$name/settings"
  for kind in orgs users; do
    if bounded "$REGISTRY_CACHE_VISIBILITY_LIMIT" gh api "$kind/$owner/packages/container/$name" --jq .visibility > "$work/visibility" 2> "$work/err"; then
      visibility="$(tr -d '\r\n' < "$work/visibility")"
      settings="https://github.com/$kind/$owner/packages/container/$name/settings"
      return 0  # passes: GitHub answered
    fi
    grep 'HTTP 404' "$work/err" > /dev/null || { visibility=unknown; return 0; }  # passes: the caller reads the word
  done
  visibility=missing
}
if [ "${REF%%/*}" = ghcr.io ]; then
  ask_visibility
  if [ "$visibility" = missing ]; then
    echo "A cache package. It must be public before it holds an archive." > "$work/pieces/readme.txt"
    bounded "$REGISTRY_CACHE_PUSH_LIMIT" push "${REF%:*}:readme" readme.txt:text/plain 2> "$work/err" ||
      quit "the package $PACKAGE could not be made (does the job grant packages: write?): $(why)"
    rm -f "$work/pieces/readme.txt"
    ask_visibility
  fi
  case "$visibility" in
    public) ;;
    unknown) quit "GitHub did not say whether the package $PACKAGE is public, so $REF is not saved ($(why))" ;;
    *) quit "the package $PACKAGE is not public, so nothing is saved to it. Its owner sets it to Public once: $settings" ;;
  esac
fi

# Windows: symlink targets are stored (-h), since Git Bash's tar cannot make a symlink. An
# archive is only ever restored on the system that saved it: the slot names it.
deref=""; if command -v cygpath >/dev/null 2>&1; then deref="-h"; fi
if command -v zstd >/dev/null 2>&1; then
  prefix=cache.tzst.
  media=application/vnd.whuppi.ci-cache.tar+zstd
  pack() { zstd -T0 -3 -q -c; }
else
  prefix=cache.tgz.
  media=application/vnd.whuppi.ci-cache.tar+gzip
  pack() { gzip -6; }
fi
{ tar --posix $deref -cPf - --files-from "$work/list" | pack | split -a 3 -b "${REGISTRY_CACHE_PIECE_BYTES:-1073741824}" - "$work/pieces/$prefix"; } 2> "$work/err" ||
  quit "$REF could not be archived ($(why))"
files=()
for f in "$work/pieces/$prefix"*; do files+=("$(basename "$f"):$media"); done

n=1
while ! bounded "$REGISTRY_CACHE_PUSH_LIMIT" push "$REF" "${files[@]}" 2> "$work/err"; do
  grep -iE '429|toomanyrequests|too many requests' "$work/err" > /dev/null ||
    quit "the push to $REF failed (does the job grant packages: write?): $(why)"
  [ "$n" -lt "$pushes" ] || quit "the push to $REF was answered 429 $pushes times, so it is not saved"
  # The registry writes its time as "retry-after: 1.5s", with the unit ms, s or m.
  pause="$(sed -nE 's/.*[Rr]etry-[Aa]fter:? *([0-9]+)(\.[0-9]+)?(ms|s|m)?([^0-9a-z].*)?$/\1 \3/p' "$work/err" | sed -n 1p)"
  case "$pause" in
    *ms) pause=1 ;;
    *m) pause=$((${pause% *} * 60)) ;;
    [0-9]*) pause=$((${pause% *} + 1)) ;;
    *) pause="$REGISTRY_CACHE_RETRY_PAUSE" ;;
  esac
  echo "the registry answered 429; push $((n + 1)) of $pushes in $pause seconds"
  sleep "$pause"
  n=$((n + 1))
done
echo "saved $(du -sh "$work/pieces" | cut -f1 | tr -d ' ') to $REF in ${#files[@]} piece(s)"
