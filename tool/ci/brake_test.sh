#!/usr/bin/env bash
# Proves brake.sh offline, with a curl that stands for GitHub's API: on only for a
# file that says on; off, with its reason, for off and for anything else; unread
# when no answer comes, after the tries; no credential sent without a token; `none`
# reads nothing; a reason cannot start a workflow command.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# The stub: STUB_BODY is the file's content; STUB_FAIL, a word of a path that fails;
# STUB_FAILS_FIRST, how many calls fail before the answers come. It writes the
# words of each call to $dir/calls.
cat > "$dir/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
url="${!#}"
n="$(wc -l < "$STUB_DIR/calls" | tr -d ' ')"
if [ "$n" -le "${STUB_FAILS_FIRST:-0}" ]; then echo "curl: (22) 502" >&2; exit 22; fi
if [ -n "${STUB_FAIL:-}" ] && [[ "$url" == *"$STUB_FAIL"* ]]; then echo "curl: (22) 404" >&2; exit 22; fi
case "$url" in
  */commits/brake) printf '0123456789abcdef0123456789abcdef01234567' ;;
  */contents/brake\?ref=0123456789abcdef0123456789abcdef01234567) printf '%s' "$STUB_BODY" ;;
  *) echo "curl: unexpected $url" >&2; exit 6 ;;
esac
STUB
chmod +x "$dir/curl"

# read_brake VAR=value...: runs brake.sh; state, commit and reason are set.
read_brake() {
  : > "$dir/calls"
  local out
  out="$(env -i PATH="$dir:$PATH" STUB_DIR="$dir" BRAKE_PAUSE=0 BRAKE_READ_LIMIT=5 "$@" bash "$here/brake.sh")" \
    || fail "brake.sh ended with an error for: $*"
  state="$(sed -n 's/^state=//p' <<< "$out")"
  commit="$(sed -n 's/^commit=//p' <<< "$out")"
  reason="$(sed -n 's/^reason=//p' <<< "$out")"
}
is() { [ "$1" = "$2" ] || fail "$3: '$1', expected '$2' (reason: $reason)"; }

read_brake STUB_BODY=$'on\n'
is "$state" on "a file that says on"
is "$commit" 0123456789abcdef0123456789abcdef01234567 "the commit that was read"
grep -F 'repos/whuppi/ci/commits/brake' "$dir/calls" > /dev/null || fail "the default repository is not whuppi/ci"
grep -F 'Authorization' "$dir/calls" > /dev/null && fail "a credential was sent without a token"
ok "on: a file that says on, read from whuppi/ci with no credential"

read_brake STUB_BODY=$'on\n' BRAKE_TOKEN=tkn BRAKE_REPO=someone/other
grep -F 'Authorization: Bearer tkn' "$dir/calls" > /dev/null || fail "the token was not sent"
grep -F 'repos/someone/other/' "$dir/calls" > /dev/null || fail "the named repository was not read"
ok "a token is sent, and another repository is read when named"

read_brake STUB_BODY=$'off\nApple wrote to us\n'
is "$state" off "a file that says off"
is "$reason" "Apple wrote to us" "the reason under off"
read_brake STUB_BODY='off'
is "$state" off "off with no reason"
is "$reason" "no reason is written" "the words for no reason"
read_brake STUB_BODY='of'
is "$state" off "nonsense"
is "$reason" "the file says neither on nor off: of" "the words for nonsense"
read_brake STUB_BODY=''
is "$state" off "an empty file"
read_brake STUB_BODY=$'on\nbut not today\n'
is "$state" off "on with more lines"
ok "anything but on is off, with the reason or what is wrong"

read_brake STUB_BODY=$'off\n::error::gotcha %0Anext\x1b[31m'
case "$reason" in *'::'* | *'%'* | *$'\x1b'*) fail "the reason could start a command: $reason" ;; esac
is "$state" off "a hostile reason"
ok "a reason cannot start a workflow command or colour the log"

read_brake STUB_FAIL=commits STUB_BODY=on
is "$state" unread "no branch"
is "$reason" "the branch brake of whuppi/ci could not be read after 3 tries" "the words for no branch"
is "$(wc -l < "$dir/calls" | tr -d ' ')" 3 "the tries"
read_brake STUB_FAIL=contents STUB_BODY=on
is "$state" unread "no file"
read_brake STUB_FAILS_FIRST=2 STUB_BODY=on
is "$state" on "a server that answers at the third try"
ok "no answer is unread, after three tries that a passing fault survives"

read_brake BRAKE_REPO=none STUB_BODY=off
is "$state" on "no brake"
is "$(wc -l < "$dir/calls" | tr -d ' ')" 0 "no read is made for none"
read_brake BRAKE_REPO='not a repo' STUB_BODY=on
is "$state" unread "a repository that is not owner/name"
ok "none reads nothing, and a bad repository name is unread"

echo "brake_test: all cases pass"
