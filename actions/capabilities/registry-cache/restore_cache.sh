#!/usr/bin/env bash
# Restores the archive of one slot from the registry, when its key allows it.
#
# The registry-cache capability's restore phase. It uses no credential: the package is public.
# Every failure is a miss with a warning and status 0: the build that follows does not depend
# on a cache. In order:
#   1. the slot's tag is resolved once to a digest, and everything after reads that digest, so
#      a save that moves the tag meanwhile changes nothing
#   2. the archive's annotations are read: another format is a miss; the same key is an exact
#      hit; another key is used only when INPUTS_FALLBACK is true. A miss downloads no archive.
#   3. the pieces are pulled (oras checks each against its digest) and joined
#   4. the members are listed before anything is unpacked. The archive is refused when a member
#      is outside INPUTS_PATH, climbs with .., or lies below a symbolic link of the archive.
#   5. the archive is unpacked; when that fails, what it wrote is removed
#
# Result: when RESULT_FILE names a file, it gets two lines at the end,
#   hit=<true: the same key; false: another key, by fallback; empty: a miss>
#   age=<seconds since the archive was saved, empty on a miss>
# and the state file STATE gets "<hit> <age>" when an archive was restored, for the save phase.
#
# Usage: REF=<registry/package:slot> STATE=<file> INPUTS_KEY=<key> INPUTS_FALLBACK=<true|false>
#        INPUTS_PATH=<paths> RUNNER_TEMP=<folder> [RESULT_FILE=<file>] restore_cache.sh
: "${REGISTRY_CACHE_ASK_LIMIT:=60}"   # seconds for one question to the registry
: "${REGISTRY_CACHE_PULL_LIMIT:=900}"   # seconds for the pieces of an archive: 2 GB at 2.5 MB/s
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/cache_lib.sh"

work="$(posix_path "$RUNNER_TEMP")/registry-cache-restore"
rm -rf "$work"; mkdir -p "$work/pieces" "$work/config"
rm -f "$STATE"
# An empty configuration folder: no credential of the machine is ever sent.
export DOCKER_CONFIG="$work/config"
export BOUNDED_SUBJECT=registry-cache

finish() {  # hit age
  rm -rf "${work:?}"
  write_result hit "$1"
  write_result age "$2"
}
# why: what the failed command said, on one line, with no workflow command in it.
why() { sed 's/^::error:://' "$work/err" | tr '\n' ' ' | cut -c1-300; }
miss() {
  echo "::warning::registry-cache: $1; treated as a miss"
  finish "" ""
  exit 0  # passes: a cache is an optimisation, and the warning names what was not restored
}
# jq on Windows ends its lines with CRLF.
read_json() { jq -r "$1" "$2" | tr -d '\r'; }

if ! bounded "$REGISTRY_CACHE_ASK_LIMIT" oras manifest fetch --descriptor "$REF" > "$work/descriptor" 2> "$work/err"; then
  if grep -i 'not found' "$work/err" > /dev/null; then
    echo "no cache for $REF"
    finish "" ""
    exit 0  # passes: a slot that nothing was saved to yet
  fi
  miss "the registry gave no answer for $REF ($(why))"
fi
digest="$(read_json '.digest // ""' "$work/descriptor" 2> "$work/err")" || digest=""
case "$digest" in sha256:*) ;; *) miss "the registry named no digest for $REF" ;; esac
archive="${REF%:*}@$digest"
bounded "$REGISTRY_CACHE_ASK_LIMIT" oras manifest fetch "$archive" > "$work/manifest" 2> "$work/err" ||
  miss "the manifest of $REF did not come ($(why))"

note() { read_json ".annotations[\"io.whuppi.ci-cache.$1\"] // \"\"" "$work/manifest" 2> /dev/null || true; }
format="$(note format)"
if [ "$format" != "$CACHE_FORMAT" ]; then
  echo "the archive of $REF has format '$format', this release reads $CACHE_FORMAT: a miss"
  finish "" ""
  exit 0  # passes: the next save replaces an archive of another format
fi
hit=false
[ "$(note key)" != "$(printf '%s' "$INPUTS_KEY" | tr -d '\r')" ] || hit=true
if [ "$hit" = false ] && [ "$INPUTS_FALLBACK" != true ]; then
  echo "the archive of $REF has another key: a miss"
  finish "" ""
  exit 0  # passes: the exact key was asked for, and the archive holds another
fi
saved="$(note saved)"
case "$saved" in '' | *[!0-9]*) saved=0 ;; esac
age=$(($(date +%s) - saved))

pieces="$(read_json '.layers[].annotations["org.opencontainers.image.title"] // "-"' "$work/manifest" 2> /dev/null)" || pieces=""
kind=""
while IFS= read -r piece; do
  case "$piece" in
    cache.tzst.[a-z][a-z][a-z]) this=tzst ;;
    cache.tgz.[a-z][a-z][a-z]) this=tgz ;;
    *) miss "$REF holds '$piece', which is no piece of an archive" ;;
  esac
  [ -z "$kind" ] || [ "$kind" = "$this" ] || miss "$REF mixes two kinds of archive"
  kind="$this"
done <<< "$pieces"
pull_pieces() { (cd "$work/pieces" && oras pull "$archive" -o . > /dev/null); }
bounded "$REGISTRY_CACHE_PULL_LIMIT" pull_pieces 2> "$work/err" || miss "the pieces of $REF did not come ($(why))"
while IFS= read -r piece; do
  [ -f "$work/pieces/$piece" ] || miss "the piece $piece of $REF is missing"
done <<< "$pieces"

# Explicit pipes, not tar's own option for the program: GNU tar and macOS's bsdtar disagree
# on how that program is driven.
unpacked() {
  if [ "$kind" = tzst ]; then cat "$work/pieces"/cache.* | zstd -d -c; else cat "$work/pieces"/cache.* | gzip -d -c; fi
}
{ unpacked | tar -tPf - > "$work/members"; } 2> "$work/err" || miss "the archive of $REF cannot be read ($(why))"
{ unpacked | tar -tvPf - > "$work/verbose"; } 2> "$work/err" || miss "the archive of $REF cannot be read ($(why))"

patterns=()
while IFS= read -r p; do [ -z "$p" ] || patterns+=("$p"); done <<< "$(cache_patterns "$INPUTS_PATH")"
[ "${#patterns[@]}" -gt 0 ] || miss "path names nothing to restore"
outside=""
while IFS= read -r m; do
  m="${m%/}"
  m="${m#./}"
  inside=false
  case "/$m/" in
    */../*) ;;
    *) for p in "${patterns[@]}"; do [[ "$m/" != $p/* ]] || { inside=true; break; }; done ;;
  esac
  [ "$inside" = true ] || { outside="$m"; break; }
done < "$work/members"
[ -z "$outside" ] || miss "the archive of $REF was refused: its member '$outside' is outside the paths of this cache"
# The two lists name the members in one order; the first letter of a verbose line is the kind.
below="$(awk '
  FNR == NR { kind[FNR] = substr($0, 1, 1); next }
  { sub(/\/$/, ""); name[FNR] = $0; if (kind[FNR] == "l") link[$0] = 1 }
  END {
    for (i = 1; i in name; i++) {
      path = name[i]
      while (match(path, /\/[^\/]*$/)) {
        path = substr(path, 1, RSTART - 1)
        if (path in link) { print name[i]; exit }
      }
    }
  }' "$work/verbose" "$work/members")"
[ -z "$below" ] || miss "the archive of $REF was refused: its member '$below' lies below a link of the archive"

# Folders that already exist keep their metadata. An archive may land inside a tree that the
# runner's user can write into but does not own: GNU tar's last step sets each folder's mode and
# time, which fails there and turns a good restore into a miss every run. macOS's bsdtar leaves
# them alone already.
keep_dirs=""
if tar --version 2>/dev/null | grep "GNU tar" >/dev/null; then keep_dirs="--no-overwrite-dir"; fi
if ! { unpacked | tar $keep_dirs -xPf -; } 2> "$work/err"; then
  { grep -v '/$' "$work/members" || true; } | tr '\n' '\0' | xargs -0 rm -f -- || true
  { grep '/$' "$work/members" || true; } | sort -r | tr '\n' '\0' | xargs -0 rmdir -- 2> /dev/null || true
  miss "the archive of $REF could not be unpacked, and what it wrote was removed ($(why))"
fi
echo "restored $(du -sh "$work/pieces" | cut -f1 | tr -d ' ') from $REF (exact: $hit, saved $((age / 3600)) hours ago)"
mkdir -p "$(dirname "$STATE")"
printf '%s %s\n' "$hit" "$age" > "$STATE"
finish "$hit" "$age"
