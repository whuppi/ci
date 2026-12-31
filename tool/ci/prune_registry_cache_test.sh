#!/usr/bin/env bash
# Proves prune_registry_cache.sh offline with a stub gh: a version with no tag goes after 2 days and
# every version after 30, -latest too; a failed delete and a failed list are red; a package that does
# not exist yet has nothing to prune; the owner's type picks the route.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
# version <id> <days old> <tags as JSON>
version() { jq -n --arg id "$1" --argjson days "$2" --argjson tags "$3" '{id: $id, updated_at: ((now - $days * 86400) | todate), metadata: {container: {tags: $tags}}}'; }
{
  version untagged-new 1 '[]'
  version untagged-old 3 '[]'
  version slot-new 29 '["gradle-linux-x64"]'
  version slot-old 31 '["avd-macos-x64"]'
  version latest-old 90 '["v2-rust-latest"]'
} | jq -s . > "$dir/versions"
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
case "$2" in
  users/*) echo "$TYPE" ;;
  --paginate)
    [ "$LIST" != missing ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    [ "$LIST" != broken ] || { echo "gh: HTTP 500" >&2; exit 1; }
    while [ $# -gt 0 ]; do [ "$1" != --jq ] || expr="$2"; shift; done
    jq -r "$expr" "$VERSIONS" ;;
  -X) [ "${4##*/}" != "$STUCK" ] ;;
esac
STUB
chmod +x "$dir/bin/gh"

run() {  # <expected exit> [VAR=value...]
  local want="$1" got=0
  shift
  : > "$dir/calls"
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" VERSIONS="$dir/versions" TYPE=Organization LIST=good STUCK=none \
    OWNER=o REPO_NAME=Repo PACKAGE_IN="" "$@" bash "$here/prune_registry_cache.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || fail "exit $got, wanted $want: $(cat "$dir/out")"
  sed -n 's/^gh api -X DELETE //p' "$dir/calls" > "$dir/deleted"
}

run 0
base=orgs/o/packages/container/repo%2Fcache/versions
[ "$(cat "$dir/deleted")" = "$base/untagged-old
$base/slot-old
$base/latest-old" ] || fail "deleted: $(cat "$dir/deleted")"
grep -F "deleted 3, kept 2, failed 0" "$dir/out" > /dev/null || fail "the counts: $(cat "$dir/out")"
ok "no tag goes after 2 days, any tag after 30, and what is younger stays"

run 0 TYPE=User PACKAGE_IN=Team/Cache
grep -Fx "users/o/packages/container/team%2Fcache/versions/slot-old" "$dir/deleted" > /dev/null || fail "the route: $(cat "$dir/deleted")"
ok "a user's package is under the users route, and a named package wins"

run 1 STUCK=slot-old
grep -F "::error::prune-registry-cache: version slot-old" "$dir/out" > /dev/null || fail "the stuck version is not named"
grep -F "deleted 2, kept 2, failed 1" "$dir/out" > /dev/null || fail "the others were not deleted: $(cat "$dir/out")"
run 1 LIST=broken
grep -F "could not be listed" "$dir/out" > /dev/null || fail "no reason: $(cat "$dir/out")"
ok "a failed delete is red after the others are done, and a failed list is red"

run 0 LIST=missing
grep -F "does not exist yet" "$dir/out" > /dev/null || fail "no reason: $(cat "$dir/out")"
ok "a package that does not exist yet has nothing to prune"

echo "prune_registry_cache_test: all cases pass"
