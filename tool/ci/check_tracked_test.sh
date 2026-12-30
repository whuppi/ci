#!/usr/bin/env bash
# Proves check_tracked.sh offline, on small repositories made by hand.
#
# The check decides whether a repository tracks an ignored file or a secret-like
# file, and, with --staged, whether the index about to be committed holds one.
# Covers: a clean repository with .env.example tracked passes; a tracked file
# that an ignore rule names fails and is printed; a tracked .env, a tracked
# *.pem, an id_ key and a *.token each fail and are printed; an untracked secret
# file passes; too many arguments exit 2. Staged: a clean staged file passes; a
# staged secret and a staged ignored file fail and are printed; a committed
# secret that is not staged passes the staged check and fails the default one.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# repo <name>: an empty repository under $dir/<name>, nothing tracked yet.
repo() {
  mkdir -p "$dir/$1"
  git -C "$dir/$1" init -q
  printf 'data/\n' > "$dir/$1/.gitignore"
}

# check <name>: sets $status; the output is in $dir/out.
check() {
  status=0
  bash "$here/check_tracked.sh" "$dir/$1" > "$dir/out" 2>&1 || status=$?
}

# check_staged <name>: the same, with --staged.
check_staged() {
  status=0
  bash "$here/check_tracked.sh" --staged "$dir/$1" > "$dir/out" 2>&1 || status=$?
}

repo clean
printf 'x\n' > "$dir/clean/.env.example"
printf 'x\n' > "$dir/clean/README.md"
git -C "$dir/clean" add -A
check clean
[ "$status" = 0 ] || fail "a clean repository exited $status: $(cat "$dir/out")"
grep -F "no ignored or secret-like file is tracked" "$dir/out" >/dev/null || fail "the clean pass line is missing: $(cat "$dir/out")"
ok "a clean repository with .env.example tracked passes"

repo ignored
mkdir -p "$dir/ignored/data"
printf 'x\n' > "$dir/ignored/data/notes.txt"
git -C "$dir/ignored" add -f data/notes.txt
check ignored
[ "$status" = 1 ] || fail "a tracked ignored file exited $status, expected 1"
grep -F "tracked but ignored by .gitignore: data/notes.txt" "$dir/out" >/dev/null || fail "the ignored file is not named: $(cat "$dir/out")"
ok "a tracked file that an ignore rule names fails and is named"

for f in .env deploy.pem id_ed25519 config/app.token; do
  name="secret-$(echo "$f" | tr '/' '_')"
  repo "$name"
  mkdir -p "$dir/$name/$(dirname "$f")"
  printf 'x\n' > "$dir/$name/$f"
  git -C "$dir/$name" add -A
  check "$name"
  [ "$status" = 1 ] || fail "a tracked $f exited $status, expected 1"
  grep -F "secret-like file tracked" "$dir/out" >/dev/null || fail "no secret finding for $f: $(cat "$dir/out")"
  grep -F "$f" "$dir/out" >/dev/null || fail "the finding does not name $f: $(cat "$dir/out")"
done
ok "a tracked .env, *.pem, an id_ key and a *.token each fail and are named"

repo untracked
printf 'x\n' > "$dir/untracked/README.md"
printf 'x\n' > "$dir/untracked/deploy.pem"
git -C "$dir/untracked" add README.md
check untracked
[ "$status" = 0 ] || fail "an untracked secret file exited $status: $(cat "$dir/out")"
ok "an untracked secret-like file passes"

repo staged-clean
printf 'x\n' > "$dir/staged-clean/README.md"
git -C "$dir/staged-clean" add README.md
check_staged staged-clean
[ "$status" = 0 ] || fail "a clean staged file exited $status: $(cat "$dir/out")"
grep -F "no ignored or secret-like file is staged" "$dir/out" >/dev/null || fail "the staged pass line is missing: $(cat "$dir/out")"
ok "a clean staged file passes"

repo staged-secret
printf 'x\n' > "$dir/staged-secret/deploy.pem"
git -C "$dir/staged-secret" add deploy.pem
check_staged staged-secret
[ "$status" = 1 ] || fail "a staged secret exited $status, expected 1"
grep -F "secret-like file tracked (matches *.pem): deploy.pem" "$dir/out" >/dev/null || fail "the staged secret is not named: $(cat "$dir/out")"
ok "a staged secret fails and is named"

repo staged-ignored
mkdir -p "$dir/staged-ignored/data"
printf 'x\n' > "$dir/staged-ignored/data/notes.txt"
git -C "$dir/staged-ignored" add -f data/notes.txt
check_staged staged-ignored
[ "$status" = 1 ] || fail "a staged ignored file exited $status, expected 1"
grep -F "tracked but ignored by .gitignore: data/notes.txt" "$dir/out" >/dev/null || fail "the staged ignored file is not named: $(cat "$dir/out")"
ok "a staged file that an ignore rule names fails and is named"

repo committed-secret
printf 'x\n' > "$dir/committed-secret/deploy.pem"
git -C "$dir/committed-secret" add deploy.pem
git -C "$dir/committed-secret" -c user.name=test -c user.email=test@example.com commit -q --no-verify -m init
printf 'x\n' > "$dir/committed-secret/README.md"
git -C "$dir/committed-secret" add README.md
check_staged committed-secret
[ "$status" = 0 ] || fail "a committed secret that is not staged made --staged exit $status: $(cat "$dir/out")"
check committed-secret
[ "$status" = 1 ] || fail "a committed secret passed the default check, exited $status"
ok "a committed secret that is not staged passes --staged and fails the default check"

status=0
bash "$here/check_tracked.sh" --staged a b > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] || fail "--staged with two arguments exited $status, expected 2"
status=0
bash "$here/check_tracked.sh" a b > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] || fail "two arguments exited $status, expected 2"
ok "two arguments exit 2, with or without --staged"

# --- an Apple team ----------------------------------------------------------
# team <repository> <path> <team>: a tracked Xcode project that names it.
team() {
  mkdir -p "$1/$(dirname "$2")"
  printf '\t\t\t\tDEVELOPMENT_TEAM = %s;\n' "$3" > "$1/$2"
  git -C "$1" add -f "$2"
}
project=ios/Runner.xcodeproj/project.pbxproj
for named in AB12CD34EF '"AB12CD34EF"'; do
  t="$dir/team-$(printf '%s' "$named" | tr -d '"' | wc -c | tr -d ' ')-${#named}"
  git init -q "$t"
  team "$t" "example_flutter/$project" "$named"
  for mode in "" --staged; do
    code=0
    out="$(bash "$here/check_tracked.sh" $mode "$t" 2>&1)" || code=$?
    [ "$code" = 1 ] || fail "a team in an example app: exit $code with '$mode': $out"
    case "$out" in *"example_flutter/$project:1: an example app names an Apple team"*) ;; *) fail "the file and the line are not named: $out" ;; esac
    case "$out" in *AB12CD34EF*) fail "the team is printed: $out" ;; esac
  done
done
ok "a team in the Xcode project of an example app fails with its line, and the team is not printed"

t="$dir/team-none"
git init -q "$t"
team "$t" "example/$project" '""'
team "$t" "example/macos/Runner.xcodeproj/project.pbxproj" '"$(TEAM)"'
team "$t" "$project" AB12CD34EF
code=0
out="$(bash "$here/check_tracked.sh" "$t" 2>&1)" || code=$?
[ "$code" = 0 ] || fail "an empty team, a variable, or the project of an app itself: exit $code: $out"
ok "an empty team and a variable pass, and so does an app that signs its own releases"

missing="$dir/no-such-root"
status=0
bash "$here/check_tracked.sh" "$missing" > "$dir/out" 2>&1 || status=$?
if [ "$status" = 2 ] && grep -F "$missing" "$dir/out" > /dev/null; then
  ok "a missing root is refused with exit 2, naming it"
else
  fail "a missing root: wanted exit 2 naming $missing, got $status: $(cat "$dir/out")"
fi

echo "check_tracked_test: all cases pass"
