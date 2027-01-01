#!/usr/bin/env bash
# Proves check_brake.sh offline, with a curl that stands for GitHub's API: a machine
# boots only when the brake says on; a brake pulled after the plan, and one that
# cannot be read, refuse it with the sentence that says to re-run all jobs.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/curl" <<'STUB'
#!/usr/bin/env bash
url="${!#}"
[ -z "${STUB_FAIL:-}" ] || exit 22
case "$url" in
  */commits/brake) printf '0123456789abcdef0123456789abcdef01234567' ;;
  *) printf '%s' "$STUB_BODY" ;;
esac
STUB
chmod +x "$dir/curl"

# check <status> <text> VAR=value...
check() {
  local want="$1" text="$2" code=0
  shift 2
  env -i PATH="$dir:$PATH" BRAKE_PAUSE=0 "$@" bash "$here/check_brake.sh" > "$dir/out" 2>&1 || code=$?
  [ "$code" = "$want" ] || fail "exit $code, expected $want for $*: $(cat "$dir/out")"
  grep -F -- "$text" "$dir/out" > /dev/null || fail "'$text' not printed for $*: $(cat "$dir/out")"
}

check 0 "the brake of whuppi/ci says on" STUB_BODY=on
ok "on boots the machine"
check 1 "the brake was pulled after this run was planned; re-run all jobs (the brake of whuppi/ci at 0123456: Apple wrote)" STUB_BODY=$'off\nApple wrote'
ok "off refuses with the sentence and the reason"
check 1 "could not be read, so no machine boots; re-run all jobs" STUB_FAIL=1 STUB_BODY=on
ok "a brake that cannot be read refuses"
check 0 "the brake of none says on" BRAKE_REPO=none STUB_BODY=off
ok "no brake boots the machine"

echo "check_brake_test: all cases pass"
