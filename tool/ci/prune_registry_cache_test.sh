#!/usr/bin/env bash
# Proves prune_registry_cache.sh offline: a stub gh answers the owner type and
# the version list from fixtures (applying --jq with real jq) and records the
# deletes. Covers: an old plain-tagged version is deleted; an old fallback
# (*-latest) version is kept; an untagged version is deleted even when fresh;
# a fresh tagged version is kept; an org owner uses the orgs route and a user
# the users route; the default package is the repository name with cache and
# is lower-cased; an explicit package wins; a failed delete is not counted and
# does not end the run. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
ago() { jq -rn --argjson s "$1" '(now - $s) | strftime("%Y-%m-%dT%H:%M:%SZ")'; }
t_old=$(ago $((30 * 86400)))
t_new=$(ago 60)

mkdir -p "$dir/bin" "$dir/f"
echo '{"type":"Organization"}' > "$dir/f/owner"
cat > "$dir/f/versions" <<EOF
[
 {"id":"v-old-tag","updated_at":"$t_old","metadata":{"container":{"tags":["k-1"]}}},
 {"id":"v-old-latest","updated_at":"$t_old","metadata":{"container":{"tags":["any-latest"]}}},
 {"id":"v-fresh-untagged","updated_at":"$t_new","metadata":{"container":{"tags":[]}}},
 {"id":"v-fresh-tag","updated_at":"$t_new","metadata":{"container":{"tags":["k-2"]}}}
]
EOF
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
if [ "$1" = api ] && [ "$2" = users/"$EXPECT_OWNER" ] && [ "$3" = --jq ]; then jq -r .type "$F/owner"; exit 0; fi
if [ "$1" = api ] && [ "$2" = --paginate ]; then
  expr=.
  shift 2
  while [ $# -gt 0 ]; do [ "$1" = --jq ] && expr="$2"; shift; done
  jq -r "$expr" "$F/versions"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = -X ]; then
  id="${4##*/}"
  case " ${STUB_FAIL_IDS:-} " in *" $id "*) exit 1 ;; esac
  exit 0
fi
exit 0
STUB
chmod +x "$dir/bin/gh"

run() {  # status in $status, out in $dir/out, calls in $dir/calls
  : > "$dir/calls"
  echo "{\"type\":\"${P_TYPE-Organization}\"}" > "$dir/f/owner"
  status=0
  (EXPECT_OWNER="${P_OWNER-fo}" F="$dir/f" CALLS="$dir/calls" \
    OWNER="${P_OWNER-fo}" REPO_NAME="${P_REPO-R}" PACKAGE_IN="${P_PKG-}" DAYS=14 \
    GH_TOKEN=x PATH="$dir/bin:$PATH" bash "$here/prune_registry_cache.sh") > "$dir/out" 2>&1 || status=$?
}

run
[ "$status" = 0 ] || fail "a normal prune exited $status: $(cat "$dir/out")"
grep -F "gh api -X DELETE orgs/fo/packages/container/r%2Fcache/versions/v-old-tag" "$dir/calls" > /dev/null || fail "the old tagged version stayed: $(cat "$dir/calls")"
grep -F "gh api -X DELETE orgs/fo/packages/container/r%2Fcache/versions/v-fresh-untagged" "$dir/calls" > /dev/null || fail "the untagged version stayed: $(cat "$dir/calls")"
if grep -F -- "v-old-latest" "$dir/calls" | grep -F DELETE > /dev/null; then fail "a fallback version was deleted"; fi
if grep -F -- "v-fresh-tag" "$dir/calls" | grep -F DELETE > /dev/null; then fail "a fresh tagged version was deleted"; fi
grep -F "deleted 2, kept 2" "$dir/out" > /dev/null || fail "the counts are wrong: $(cat "$dir/out")"
ok "old plain-tagged and every untagged version go; fallback and fresh tagged versions stay, and the counts say so"

P_OWNER=usr P_TYPE=User run
grep -F "gh api -X DELETE users/usr/packages/container/r%2Fcache/versions/v-old-tag" "$dir/calls" > /dev/null || fail "no user route: $(cat "$dir/calls")"
ok "a user owner is pruned under the users route"

P_PKG=Team/Cache run
grep -F "team%2Fcache/versions/v-old-tag" "$dir/calls" > /dev/null || fail "the explicit package was not lower-cased and used: $(cat "$dir/calls")"
ok "an explicit package wins and is lower-cased"

STUB_FAIL_IDS=v-old-tag run
[ "$status" = 0 ] || fail "a failed delete ended the run: exit $status"
grep -F "deleted 1, kept 2" "$dir/out" > /dev/null || fail "the failed delete was counted: $(cat "$dir/out")"
ok "a failed delete is not counted and does not end the run"

echo "prune_registry_cache_test: all cases pass"
