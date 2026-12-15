#!/usr/bin/env bash
# Proves install_hooks.sh offline, in small repositories made by hand.
#
# The decision: the script writes the commit-msg and pre-commit hooks into the
# clone's own hooks folder, and writes nothing when a hook of its own is there
# or core.hooksPath is set. Covers: an install into a fresh repository; a second
# install; a commit message the installed commit-msg hook refuses and accepts;
# a staged secret the installed pre-commit hook refuses, and a clean commit it
# accepts; a foreign commit-msg hook left alone, its name printed; a
# core.hooksPath setting named, with nothing written. The hooks call the tools
# through tool/ci_tool.sh: the test copies that wrapper into each repository,
# or a stand-in for it when this tree has none, with CI_TOOL_ROOT set to this
# tree. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
ci="$(cd "$here/../.." && pwd)"
export CI_TOOL_ROOT="$ci"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# new_repo <name>: a repository under $dir/<name> with the wrapper in its tool folder.
new_repo() {
  local d="$dir/$1"
  mkdir -p "$d/tool"
  git -C "$d" init -q
  if [ -f "$ci/tool/ci_tool.sh" ]; then
    cp "$ci/tool/ci_tool.sh" "$d/tool/ci_tool.sh"
  else
    cat > "$d/tool/ci_tool.sh" <<'WRAPPER'
#!/usr/bin/env bash
# Test stand-in for the wrapper: runs <ci tree>/<path> with the arguments after it.
root="${CI_TOOL_ROOT:?}"
path="$1"
shift
exec bash "$root/$path" "$@"
WRAPPER
  fi
  chmod +x "$d/tool/ci_tool.sh"
}

# install <name>: runs the installer in the repository; sets $status, output in $dir/out.
install() {
  status=0
  (cd "$dir/$1" && bash "$here/install_hooks.sh") > "$dir/out" 2>&1 || status=$?
}

new_repo fresh
install fresh
[ "$status" = 0 ] || fail "a fresh install exited $status: $(cat "$dir/out")"
for name in commit-msg pre-commit; do
  h="$dir/fresh/.git/hooks/$name"
  [ -x "$h" ] || fail "$name was not installed executable"
  grep -F "installed by tool/ci/install_hooks.sh" "$h" >/dev/null || fail "$name lacks the marker"
done
grep -F 'exec bash tool/ci_tool.sh tool/ci/check_commit_msg.sh "$1"' "$dir/fresh/.git/hooks/commit-msg" >/dev/null || fail "commit-msg does not call its tool through the wrapper"
grep -F 'exec bash tool/ci_tool.sh tool/ci/check_tracked.sh --staged' "$dir/fresh/.git/hooks/pre-commit" >/dev/null || fail "pre-commit does not call its tool through the wrapper"
ok "a fresh install writes both hooks, executable, calling their tools through the wrapper"

install fresh
[ "$status" = 0 ] || fail "a second install exited $status: $(cat "$dir/out")"
ok "a second install replaces its own hooks and passes"

printf 'added a thing\n' > "$dir/msg-bad"
printf 'feat: a thing\n' > "$dir/msg-good"
(cd "$dir/fresh" && sh .git/hooks/commit-msg "$dir/msg-bad") > "$dir/out" 2>&1 && fail "the installed commit-msg hook accepted 'added a thing'"
grep -F "'added a thing'" "$dir/out" >/dev/null || fail "the refusal does not name the title: $(cat "$dir/out")"
(cd "$dir/fresh" && sh .git/hooks/commit-msg "$dir/msg-good") > "$dir/out" 2>&1 || fail "the installed commit-msg hook refused 'feat: a thing': $(cat "$dir/out")"
ok "the installed commit-msg hook refuses a bad title with it named, and accepts a good one"

printf 'x\n' > "$dir/fresh/deploy.pem"
git -C "$dir/fresh" add deploy.pem
(cd "$dir/fresh" && sh .git/hooks/pre-commit) > "$dir/out" 2>&1 && fail "the installed pre-commit hook accepted a staged secret"
grep -F "deploy.pem" "$dir/out" >/dev/null || fail "the pre-commit refusal does not name the file: $(cat "$dir/out")"
git -C "$dir/fresh" rm -q --cached deploy.pem
printf 'x\n' > "$dir/fresh/README.md"
git -C "$dir/fresh" add README.md
(cd "$dir/fresh" && sh .git/hooks/pre-commit) > "$dir/out" 2>&1 || fail "the installed pre-commit hook refused a clean stage: $(cat "$dir/out")"
ok "the installed pre-commit hook refuses a staged secret with it named, and accepts a clean stage"

new_repo foreign
printf '#!/bin/sh\necho foreign\n' > "$dir/foreign/.git/hooks/commit-msg"
install foreign
[ "$status" = 1 ] || fail "a foreign hook did not stop the install: exit $status"
grep -F ".git/hooks/commit-msg is not a hook of whuppi/ci" "$dir/out" >/dev/null || fail "the foreign hook is not named: $(cat "$dir/out")"
grep -F "echo foreign" "$dir/foreign/.git/hooks/commit-msg" >/dev/null || fail "the foreign hook was overwritten"
[ ! -e "$dir/foreign/.git/hooks/pre-commit" ] || fail "the install wrote pre-commit beside a foreign hook"
ok "a foreign commit-msg hook is named and left alone, and nothing else is written"

new_repo hookspath
git -C "$dir/hookspath" config core.hooksPath custom
install hookspath
[ "$status" = 1 ] || fail "core.hooksPath did not stop the install: exit $status"
grep -F "core.hooksPath is set to 'custom'" "$dir/out" >/dev/null || fail "core.hooksPath is not named: $(cat "$dir/out")"
[ ! -e "$dir/hookspath/custom" ] || fail "the install wrote into the core.hooksPath folder"
[ ! -e "$dir/hookspath/.git/hooks/commit-msg" ] || fail "the install wrote into .git/hooks with core.hooksPath set"
ok "a core.hooksPath setting is named, and nothing is written"

echo "install_hooks_test: all cases pass"
