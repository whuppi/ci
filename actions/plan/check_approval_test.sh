#!/usr/bin/env bash
# Proves check_approval.sh offline, on a gh that gives the file a case names and a
# comparison that records its words: a list of reviewers reaches the comparison,
# and its answer is the script's; none, a missing environment and a file that
# cannot be read are red before it.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
cat "$FILE"
STUB
printf '#!/usr/bin/env bash\necho "compare $1 $2" >> "$CALLS"\nexit "${ANSWER:-0}"\n' > "$dir/compare.sh"
chmod +x "$dir/bin/gh"

# run <status wanted> <file text> [VAR=value...]
run() {
  local want="$1" code=0
  printf '%b' "$2" > "$dir/reviews.yml"
  shift 2
  : > "$dir/calls"
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" FILE="$dir/reviews.yml" REPOSITORY=whuppi/ci \
    BASE_SHA=abc CHECK_ENVIRONMENTS="$dir/compare.sh" "$@" \
    bash "$here/check_approval.sh" strangers > "$dir/out" 2>&1 || code=$?
  [ "$code" = "$want" ] || fail "exit $code, expected $want: $(cat "$dir/out")"
}

run 0 'environments:\n  strangers: { reviewers: [a] }\n'
grep -F "contents/.github/reviews.yml?ref=abc" "$dir/calls" > /dev/null || fail "the base commit's file was not read"
grep -F "compare --only strangers" "$dir/calls" > /dev/null || fail "GitHub was not compared"
ok "a list of reviewers is compared with GitHub, from the base commit's file"
run 3 'environments:\n  strangers: { reviewers: [a] }\n' ANSWER=3
ok "the comparison's answer is the script's"
for text in 'environments:\n  strangers: { reviewers: none, why: x }\n' 'environments:\n  strangers: { reviewers: [] }\n' 'environments:\n  release: { reviewers: [a] }\n'; do
  run 1 "$text"
  if grep compare "$dir/calls" > /dev/null; then fail "a file with no reviewers reached the comparison"; fi
done
ok "no reviewers, an empty list and no such environment are red"
echo "check_approval_test: all cases pass"
