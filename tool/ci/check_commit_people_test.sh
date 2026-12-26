#!/usr/bin/env bash
# Proves check_commit_people.sh offline, on repositories of its own, with the
# shipped list of tools (tool/ai-tools.txt).
#
# The decision: an author or committer that is a listed tool fails, by its name
# or by its address; a trailer that names one fails; a person passes, one whose
# longer name holds a tool's too, and so do the two default bots and a pair the
# package allows. A message that only talks about a tool passes. The package's
# switch and allow file are read from the base of a range, never from its own
# commits, and from the working tree by the hook. Covers both modes: every
# commit of a range (CI), and the identity git is about to write with the
# message file (the hook). Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
script="$here/check_commit_people.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
# A tool's shell exports these, and they would decide who every commit is by.
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

repo="$dir/repo"
git init -q "$repo"
git -C "$repo" config user.name 'Ada Person'
git -C "$repo" config user.email ada@example.com
git -C "$repo" commit -q --allow-empty -m 'chore: base'
first=$(git -C "$repo" rev-parse HEAD)
base="$first"

# commit <message> [VAR=value…]: a commit on the range, with the given identity.
commit() {
  local message="$1"
  shift
  env "$@" git -C "$repo" commit -q --allow-empty --cleanup=verbatim -m "$message"
}
# reset: drops every commit after base.
reset_range() { git -C "$repo" reset -q --hard "$base"; }

# run_range: the range check of base..HEAD; sets $status, output in $dir/out.
run_range() {
  status=0
  (cd "$repo" && bash "$script" --range "$base" HEAD) > "$dir/out" 2>&1 || status=$?
}

# bad <title> <field> <message> [VAR=value…]: one commit that must fail, naming the field.
bad() {
  local title="$1" field="$2"
  shift 2
  reset_range
  commit "$@"
  run_range
  [ "$status" = 1 ] || fail "$title exited $status, expected 1: $(cat "$dir/out")"
  grep -F "the $field names a tool" "$dir/out" > /dev/null || fail "$title does not name the $field: $(cat "$dir/out")"
  ok "$title fails, naming the $field"
}
# good <title> <message> [VAR=value…]
good() {
  local title="$1"
  shift
  reset_range
  commit "$@"
  run_range
  [ "$status" = 0 ] || fail "$title exited $status: $(cat "$dir/out")"
  ok "$title passes"
}

good "a person's commit" 'feat: a thing'
good 'a person with a co-author who is a person' $'feat: x\n\nCo-authored-by: Bo Person <bo@example.com>'

bad "a tool's name with a person's address" author 'feat: x' GIT_AUTHOR_NAME=Codex GIT_AUTHOR_EMAIL=123+person@users.noreply.github.com
bad "a tool's committer name alone" committer 'feat: x' GIT_COMMITTER_NAME=Codex
bad "a tool's committer name of several words" committer 'feat: x' 'GIT_COMMITTER_NAME=Cursor Agent'
bad "a listed address alone" author 'feat: x' GIT_AUTHOR_EMAIL=noreply@anthropic.com
bad "a listed address pattern, any case" committer 'feat: x' 'GIT_COMMITTER_EMAIL=198982749+Copilot@users.noreply.github.com'
bad "a bot's address with its brackets" author 'feat: x' GIT_AUTHOR_NAME=Ada 'GIT_AUTHOR_EMAIL=158243242+devin-ai-integration[bot]@users.noreply.github.com'

bad 'Co-authored-by a tool' 'co-authored-by trailer' $'feat: x\n\nCo-authored-by: Codex <noreply@openai.com>'
bad 'Co-authored-by a tool by address alone' 'co-authored-by trailer' $'feat: x\n\nCo-Authored-By: Someone <noreply@anthropic.com>'
bad 'Signed-off-by a tool' 'signed-off-by trailer' $'feat: x\n\nSigned-off-by: Claude <ada@example.com>'
bad 'Reviewed-by a tool' 'reviewed-by trailer' $'feat: x\n\nReviewed-by: Copilot <x@example.com>'
bad 'Assisted-by a tool' 'assisted-by trailer' $'feat: x\n\nAssisted-by: Claude Code'
bad 'Generated-by a tool' 'generated-by trailer' $'feat: x\n\nGenerated-by: aider (gpt)'
bad 'Generated-with a tool' 'generated-with trailer' $'feat: x\n\nGenerated-with: Crush:some-model'
bad 'a Generated with line' "'Generated with' line" $'feat: x\n\nGenerated with [Claude Code](https://claude.com/claude-code)'
bad 'a Generated with line after an emoji' "'Generated with' line" $'feat: x\n\n\xf0\x9f\xa4\x96 Generated with [Claude Code](https://claude.com/claude-code)'
good 'an Assisted-by that names no listed tool' $'feat: x\n\nAssisted-by: a pair of eyes'
good 'a Generated with line that names no listed tool' $'feat: x\n\nGenerated with a spreadsheet'
good 'a message that talks about tools' $'fix: the codex of rules\n\nWorks around a Claude Code bug, and Copilot too.\nThe report said Co-authored-by: Claude is wrong here.'
good 'a tool name inside a longer word' 'feat: x' 'GIT_AUTHOR_NAME=Claudette Person'

# A name row is a whole name: the bare one a tool writes fails, a person whose
# name holds it passes.
for name in Claude 'claude code' 'Claude Opus 4.6' Devin Junie 'Cursor Agent' 'aider (some-model)' 'Ada Person (aider)' 'copilot-swe-agent[bot]'; do
  bad "the name '$name'" author 'feat: x' "GIT_AUTHOR_NAME=$name"
  bad "a trailer of '$name'" 'co-authored-by trailer' "feat: x"$'\n\n'"Co-authored-by: $name <someone@example.com>"
done
for name in 'Claude Dupont' 'Devin Shah' 'Junie Park' 'Dr Claude' 'Amp Lee'; do
  good "the name '$name'" 'feat: x' "GIT_AUTHOR_NAME=$name"
  good "a trailer of '$name'" "feat: x"$'\n\n'"Co-authored-by: $name <someone@example.com>"
done

# The two default bots, exactly as GitHub writes them, and only those.
good 'the GitHub Actions bot' 'chore: x' 'GIT_AUTHOR_NAME=github-actions[bot]' 'GIT_AUTHOR_EMAIL=41898282+github-actions[bot]@users.noreply.github.com' \
  'GIT_COMMITTER_NAME=github-actions[bot]' 'GIT_COMMITTER_EMAIL=41898282+github-actions[bot]@users.noreply.github.com'
good 'Dependabot' $'build: x\n\nSigned-off-by: dependabot[bot] <support@github.com>' 'GIT_AUTHOR_NAME=dependabot[bot]' 'GIT_AUTHOR_EMAIL=49699333+dependabot[bot]@users.noreply.github.com' \
  GIT_COMMITTER_NAME=GitHub GIT_COMMITTER_EMAIL=noreply@github.com

# on_base <file> <content>: a new base that holds the package's file, as a
# merged pull request leaves it; plain_base goes back to a base with none.
on_base() {
  git -C "$repo" reset -q --hard "$first"
  mkdir -p "$repo/tool"
  printf '%b' "$2" > "$repo/$1"
  git -C "$repo" add "$1"
  git -C "$repo" commit -q -m 'chore: rules'
  base=$(git -C "$repo" rev-parse HEAD)
}
plain_base() {
  base="$first"
  reset_range
}
# in_range <file> <content>: the pull request's own commit that adds the file.
in_range() {
  mkdir -p "$repo/tool"
  printf '%b' "$2" > "$repo/$1"
  git -C "$repo" add "$1"
  git -C "$repo" commit -q -m 'chore: rules'
}
expect() {  # <status> <title> <text the output holds>
  [ "$status" = "$1" ] || fail "$2 exited $status, expected $1: $(cat "$dir/out")"
  grep -F -e "$3" "$dir/out" > /dev/null || fail "$2 does not say '$3': $(cat "$dir/out")"
  ok "$2"
}

# A person who commits under a tool's whole name: fails with the line to add,
# then passes once that line is on the base.
bad 'a person who commits under a bare tool name' author 'feat: x' GIT_AUTHOR_NAME=Claude GIT_AUTHOR_EMAIL=claude.martin@example.com
expect 1 'the message gives the exact allow line' '    Claude <claude.martin@example.com>'
expect 1 'and says a maintainer adds it on the base branch' 'a maintainer adds this line to tool/commit-people-allow.txt on the base branch'
reset_range
commit 'feat: x' GIT_AUTHOR_EMAIL=noreply@anthropic.com
run_range
! grep -F 'a maintainer adds' "$dir/out" > /dev/null || fail "an allow line is offered for a tool's address: $(cat "$dir/out")"
ok "a tool's address is offered no allow line"

on_base tool/commit-people-allow.txt '# a colleague\nClaude <claude.martin@example.com>\n'
commit 'feat: x' GIT_AUTHOR_NAME=Claude GIT_AUTHOR_EMAIL=claude.martin@example.com
run_range
expect 0 'a base with the allow line passes that person' 'none names a tool'
commit $'feat: x\n\nCo-authored-by: Claude <claude.martin@example.com>'
run_range
expect 0 'the allow line holds in a trailer too' 'none names a tool'
commit 'feat: x' GIT_AUTHOR_NAME=Claude GIT_AUTHOR_EMAIL=other@example.com
run_range
expect 1 'the line allows that pair alone' 'the author names a tool'

on_base tool/commit-people-allow.txt 'Claude claude.martin@example.com\n'
run_range
expect 2 'a malformed allow row exits 2' 'a row is'

plain_base
in_range tool/commit-people-allow.txt 'Codex <ada@example.com>\n'
commit 'feat: x' GIT_AUTHOR_NAME=Codex
run_range
expect 1 'a pull request that allows its own tool author fails' 'the author names a tool'
expect 1 'and it says the base copy was used' "the base branch's copy of tool/commit-people-allow.txt was used"

# The switch.
plain_base
in_range tool/commit-people.conf 'check=off\n'
commit 'feat: x' GIT_AUTHOR_NAME=Codex
run_range
expect 1 'a pull request that switches the check off for itself fails' 'the author names a tool'
expect 1 'and it says the base copy was used' "the base branch's copy of tool/commit-people.conf was used"

on_base tool/commit-people.conf '# no tools rule here\ncheck=off\n'
commit 'feat: x' GIT_AUTHOR_NAME=Codex
run_range
expect 0 'a base with check=off passes and says so' 'commit people: switched off by tool/commit-people.conf'
! grep -F "base branch's copy" "$dir/out" > /dev/null || fail "an unchanged file is named as changed: $(cat "$dir/out")"

on_base tool/commit-people.conf 'check=on\r\n'
commit 'feat: x' GIT_AUTHOR_NAME=Codex
run_range
expect 1 'check=on checks, with a Windows line ending' 'the author names a tool'

for content in 'check=maybe\n' 'checks=off\n' 'check=off\ncheck=on\n' '# nothing\n' 'check=off \n'; do
  on_base tool/commit-people.conf "$content"
  run_range
  [ "$status" = 2 ] || fail "the switch '$content' exited $status, expected 2: $(cat "$dir/out")"
done
ok "a switch file with another value, key, count of rows or a trailing space exits 2"
plain_base

# A pull request's own copies are never used to judge it, but their form is
# checked, so a broken file cannot be merged.
plain_base
in_range tool/commit-people.conf '# mine\ncheck=of\n'
run_range
expect 2 'a pull request that adds a malformed switch file exits 2' "tool/commit-people.conf line 2 (the pull request's copy)"
plain_base
in_range tool/commit-people-allow.txt '# mine\n\nAda ada@example.com\n'
run_range
expect 2 'a pull request that adds a malformed allow file exits 2' "tool/commit-people-allow.txt line 3 (the pull request's copy)"
on_base tool/commit-people.conf 'check=off\n'
printf 'check=on\ncheck=on\n' > "$repo/tool/commit-people.conf"
git -C "$repo" commit -q -am 'chore: break the switch'
run_range
expect 2 'a broken copy is refused when the base switches the check off too' "line 2 (the pull request's copy)"
plain_base
in_range tool/commit-people.conf 'check=off\n'
commit 'feat: x' GIT_AUTHOR_NAME=Codex
run_range
expect 1 'a pull request with a well-formed check=off is still judged by the base' 'the author names a tool'
for file in commit-people.conf commit-people-allow.txt; do
  on_base "tool/$file" 'nonsense\n'
  commit 'feat: x'
  run_range
  expect 2 "a base that already holds a malformed $file exits 2" "tool/$file line 1 (the base branch's copy)"
  expect 2 'and says who fixes it' 'A maintainer fixes it on the base branch'
done
plain_base

# One bad commit among good ones: only it is named.
reset_range
commit 'feat: one'
commit $'feat: two\n\nCo-authored-by: Codex <noreply@openai.com>'
two=$(git -C "$repo" rev-parse --short HEAD)
commit 'feat: three'
run_range
[ "$status" = 1 ] || fail "a range with one bad commit exited $status: $(cat "$dir/out")"
[ "$(grep -c '::error::' "$dir/out")" = 1 ] || fail "not exactly one offence: $(cat "$dir/out")"
grep -F "commit $two:" "$dir/out" > /dev/null || fail "the bad commit is not named: $(cat "$dir/out")"
ok "a range with one bad commit names only that one and exits 1"

# The printed fixes work: each is run as printed, then the range passes.
apply() {  # <line of the output that holds the command>
  local fix
  fix=$(sed -n "s/^    \($1.*\)\$/\1/p" "$dir/out" | sed -n 1p)
  [ -n "$fix" ] || fail "no fix starting '$1' in: $(cat "$dir/out")"
  (cd "$repo" && GIT_EDITOR=true bash -c "$fix" > "$dir/fix.log" 2>&1) || fail "the fix failed: $fix: $(cat "$dir/fix.log")"
}
apply 'git rebase'
run_range
[ "$status" = 0 ] || fail "the range fix of a trailer did not clean the range: $(cat "$dir/out")"
ok "the printed range fix drops a trailer from the range"

reset_range
commit $'feat: x\n\nCo-authored-by: Codex "quoted" $HOME <noreply@openai.com>'
run_range
apply 'git log'
run_range
[ "$status" = 0 ] || fail "the last-commit fix did not drop the trailer: $(cat "$dir/out")"
[ "$(git -C "$repo" log -1 --format=%s)" = 'feat: x' ] || fail "the fix changed the subject"
ok "the printed last-commit fix drops a trailer with quotes and signs in it"

reset_range
commit 'feat: x' GIT_AUTHOR_NAME=Codex
commit 'feat: y' GIT_AUTHOR_NAME=Codex
run_range
apply 'git rebase'
run_range
[ "$status" = 0 ] || fail "the range fix of an author did not clean the range: $(cat "$dir/out")"
[ "$(git -C "$repo" log -1 --format=%an)" = 'Ada Person' ] || fail "the fix did not set the configured author"
ok "the printed range fix gives the commits the contributor's identity"

# The hook: the identity git is about to write and the message file.
hook() {  # <message> [VAR=value…]
  local message="$1"
  shift
  printf '%b' "$message" > "$dir/msg"
  status=0
  (cd "$repo" && env "$@" bash "$script" --message "$dir/msg") > "$dir/out" 2>&1 || status=$?
}
hook 'feat: x\n'
[ "$status" = 0 ] || fail "a person's message exited $status: $(cat "$dir/out")"
hook 'feat: x\n' GIT_AUTHOR_NAME=Codex
[ "$status" = 1 ] || fail "a tool author in the hook exited $status: $(cat "$dir/out")"
grep -F 'the author names a tool' "$dir/out" > /dev/null || fail "the field is not named: $(cat "$dir/out")"
hook 'feat: x\n' GIT_COMMITTER_EMAIL=cursoragent@cursor.com
[ "$status" = 1 ] || fail "a tool committer in the hook exited $status: $(cat "$dir/out")"
hook 'feat: x\n\nCo-authored-by: Codex <noreply@openai.com>\n'
[ "$status" = 1 ] || fail "a tool trailer in the hook exited $status: $(cat "$dir/out")"
ok "the hook judges the author, the committer and the trailers"
# The hook refused a commit with work staged; the printed command makes it.
echo work > "$repo/work.txt"
git -C "$repo" add work.txt
apply 'git commit -m'
[ "$(git -C "$repo" log -1 --format=%B)" = 'feat: x' ] || fail "the hook's fix left: $(git -C "$repo" log -1 --format=%B)"
ok "the printed hook fix commits the message without the line"
hook 'feat: x\n\n# Please enter the commit message for your changes.\n# Co-authored-by: Codex <noreply@openai.com>\n# ------------------------ >8 ------------------------\nCo-authored-by: Codex <noreply@openai.com>\n'
[ "$status" = 0 ] || fail "git's comment lines and the diff below the scissors are judged: $(cat "$dir/out")"
hook 'feat: x\n\n# Co-authored-by: Codex <noreply@openai.com>\n'
[ "$status" = 1 ] || fail "a kept # line with a tool's address passed: $(cat "$dir/out")"
hook 'feat: x\n\nx -- >8 --\nCo-authored-by: Codex <noreply@openai.com>\n'
[ "$status" = 1 ] || fail "a line that only looks like the scissors cut the message: $(cat "$dir/out")"
ok "comment lines and the text below the scissors line are not judged"

# The hook reads the package's files from the working tree, committed or not.
mkdir -p "$repo/tool"
printf 'check=off\n' > "$repo/tool/commit-people.conf"
hook 'feat: x\n' GIT_AUTHOR_NAME=Codex
expect 0 'the hook obeys the working tree switch' 'commit people: switched off by tool/commit-people.conf'
printf 'nonsense\n' > "$repo/tool/commit-people.conf"
hook 'feat: x\n'
expect 2 'a malformed switch stops the hook with exit 2' 'a row is check=on, check=off or since=<commit>'
rm "$repo/tool/commit-people.conf"
printf 'Codex <ada@example.com>\n' > "$repo/tool/commit-people-allow.txt"
hook 'feat: x\n' GIT_AUTHOR_NAME=Codex
expect 0 'the hook obeys the working tree allow file' 'none names a tool'
rm "$repo/tool/commit-people-allow.txt"

# The real hook path: git gives the hook the identity of --author.
printf '#!/bin/sh\nexec bash %s --message "$1"\n' "'$script'" > "$repo/.git/hooks/commit-msg"
chmod +x "$repo/.git/hooks/commit-msg"
status=0
git -C "$repo" commit -q --allow-empty --author='Codex <p@example.com>' -m 'feat: x' > "$dir/out" 2>&1 || status=$?
[ "$status" != 0 ] || fail "git committed an author that is a tool"
grep -F 'the author names a tool' "$dir/out" > /dev/null || fail "the hook did not name the author: $(cat "$dir/out")"
git -C "$repo" commit -q --allow-empty -m 'feat: x' > "$dir/out" 2>&1 || fail "git refused a person: $(cat "$dir/out")"
rm "$repo/.git/hooks/commit-msg"
ok "git's own commit-msg hook refuses --author of a tool and passes a person"

# It cannot judge: exit 2.
for args in '' '--range' "--range $base" "--message $dir/none" "--range nosuch HEAD"; do
  status=0
  (cd "$repo" && bash "$script" $args) > "$dir/out" 2>&1 || status=$?
  [ "$status" = 2 ] || fail "'$args' exited $status, expected 2: $(cat "$dir/out")"
done
printf 'nonsense\n' > "$dir/list.txt"
status=0
(cd "$repo" && CHECK_PEOPLE_TOOLS="$dir/list.txt" bash "$script" --range "$base" HEAD) > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] || fail "a malformed list exited $status, expected 2: $(cat "$dir/out")"
ok "wrong arguments, a missing message, an unknown rev and a malformed list exit 2"

reset_range
# --- trailer forms --------------------------------------------------------------
bad 'a space before the colon' 'co-authored-by trailer' $'feat: x\n\nCo-authored-by : Codex <noreply@openai.com>'
bad 'a continuation line' 'co-authored-by trailer' $'feat: x\n\nCo-authored-by: A Person\n <noreply@openai.com>'
for key in Co-developed-by Authored-by Suggested-by Acked-by Tested-by On-behalf-of; do
  bad "a $key trailer" "$(printf '%s' "$key" | tr 'A-Z' 'a-z') trailer" $'feat: x\n\n'"$key"': Codex <p@example.com>'
done
bad "a tool's address on a line of prose" line $'feat: x\n\nsee the log of <noreply@anthropic.com> for more'
bad "a tool's address with a tag" 'co-authored-by trailer' $'feat: x\n\nCo-authored-by: A Person <noreply+x@anthropic.com>'
good 'a person with an address that looks like no tool' $'feat: x\n\nsee <ada+x@example.com>'

# --- the disclosure lines take the tool as a value, never a word of prose ---------
good "a 'Generated with' line about a cursor" $'feat: x\n\nGenerated with cursor-based pagination helpers'
good 'an Assisted-by of a person called Claude' $'feat: x\n\nAssisted-by: Claude Dupont <c@x.fr>'
good 'an Assisted-by of a person called Devin' $'feat: x\n\nAssisted-by: Devin Shah'
bad 'Reported-by of a bare tool name' 'reported-by trailer' $'feat: x\n\nReported-by: Devin'
grep -F "write their address too, as 'Devin <address>'" "$dir/out" > /dev/null || fail "no real way to allow a name with no address: $(cat "$dir/out")"
grep -F 'Devin <Devin>' "$dir/out" > /dev/null && fail "the allow line offered is not one: $(cat "$dir/out")"
ok 'a name with no address is offered a line that can be written'
bad 'a disclosure of a tool' 'assisted-by trailer' $'feat: x\n\nAssisted-by: Claude Code'
bad 'a disclosure with a version' 'assisted-by trailer' $'feat: x\n\nAssisted-by: Claude Sonnet 5.5'
bad 'a disclosure of a dotted model' 'assisted-by trailer' $'feat: x\n\nAssisted-by: Claude 3.5 Sonnet'
bad 'an author named after a dotted model' author 'feat: x' 'GIT_AUTHOR_NAME=Claude 3.5 Sonnet'
bad 'a disclosure of a Mythos model' 'assisted-by trailer' $'feat: x\n\nAssisted-by: Claude Mythos 5'
bad 'a markdown link to a tool' "'Generated with' line" $'feat: x\n\nGenerated with [Claude Code](https://claude.com/claude-code)'

# --- the pull request's own commits, and the floor ------------------------------
reset_range
commit 'feat: x' GIT_AUTHOR_NAME=Codex GIT_COMMITTER_NAME=Codex
status=0
(cd "$repo" && bash "$script" --pull-request "$base" "$base") > "$dir/out" 2>&1 || status=$?
[ "$status" = 1 ] || fail "an empty pull request range passed: $(cat "$dir/out")"
grep -F 'nothing was judged' "$dir/out" > /dev/null || fail "the empty range is not named: $(cat "$dir/out")"
ok "an empty range in the workflow's mode fails and says it judged nothing"

# The merge commit of a pull request: its head's commits alone, though base moved.
reset_range
git -C "$repo" checkout -q -b tool
commit 'feat: x' GIT_AUTHOR_NAME=Codex GIT_COMMITTER_NAME=Codex
head=$(git -C "$repo" rev-parse HEAD)
git -C "$repo" checkout -q -
git -C "$repo" checkout -q -b newer
commit 'chore: moved' GIT_AUTHOR_NAME=Ada
git -C "$repo" merge -q --no-ff -m 'Merge the pull request' "$head"
status=0
(cd "$repo" && bash "$script" --pull-request "$base" "$head") > "$dir/out" 2>&1 || status=$?
[ "$status" = 1 ] || fail "the merge commit's range was not judged: $(cat "$dir/out")"
grep -F '1 checked' "$dir/out" > /dev/null || [ "$(grep -c 'names a tool: Codex' "$dir/out")" -ge 1 ] || fail "the head's commit was not judged: $(cat "$dir/out")"
git -C "$repo" checkout -q -
git -C "$repo" branch -q -D tool newer
ok "a pull request's merge commit gives exactly the commits the pull request brings"

# The base moved on and the branch took it in, while the event still names the
# older base sha: what is already on the base is not the pull request's.
reset_range
branch=$(git -C "$repo" symbolic-ref --short HEAD)
git -C "$repo" checkout -q -b moved
commit 'chore: already on the base' GIT_AUTHOR_NAME=Codex GIT_COMMITTER_NAME=Codex
git -C "$repo" checkout -q -b updated
commit 'feat: the pull request' GIT_AUTHOR_NAME=Ada
head=$(git -C "$repo" rev-parse HEAD)
git -C "$repo" checkout -q moved
git -C "$repo" merge -q --no-ff -m 'Merge the pull request' "$head"
status=0
(cd "$repo" && bash "$script" --pull-request "$base" "$head") > "$dir/out" 2>&1 || status=$?
[ "$status" = 0 ] || fail "commits already on the base were judged: $(cat "$dir/out")"
grep -F '1 checked' "$dir/out" > /dev/null || fail "not exactly the pull request's commit was judged: $(cat "$dir/out")"
git -C "$repo" checkout -q "$branch"
git -C "$repo" branch -q -D updated moved
ok "commits the base already has are not judged, though the base sha is old"

# since=: what is not newer than the commit is not judged.
reset_range
commit 'feat: old' GIT_AUTHOR_NAME=Codex GIT_COMMITTER_NAME=Codex
since=$(git -C "$repo" rev-parse HEAD)
commit 'feat: new' GIT_AUTHOR_NAME=Ada
mkdir -p "$repo/tool"
printf 'check=on\nsince=%s\n' "$since" > "$repo/tool/commit-people.conf"
git -C "$repo" add tool/commit-people.conf
git -C "$repo" commit -q -m 'chore: since'
status=0
(cd "$repo" && bash "$script" --range "$base" HEAD) > "$dir/out" 2>&1 || status=$?
[ "$status" = 0 ] || fail "history before since= was judged when the base has no conf: $(cat "$dir/out")"
grep -F 'not judged' "$dir/out" > /dev/null || fail "the commits left out are not counted: $(cat "$dir/out")"
ok "since= of the pull request's conf is used when the base has none"
printf 'check=on\nsince=nothex\n' > "$repo/tool/commit-people.conf"
git -C "$repo" commit -q -a -m 'chore: bad since'
status=0
(cd "$repo" && bash "$script" --range "$base" HEAD) > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] || fail "a since= that is no commit id: exit $status: $(cat "$dir/out")"
ok "a since= that is no commit id is refused"
reset_range
rm -rf "$repo/tool"

# The bots' identities are the ones their commits carry.
grep -F 'git config user.email "github-actions[bot]@users.noreply.github.com"' "$here/../../actions/upgrade-pr/upgrade_pr.sh" > /dev/null \
  || fail "the upgrade job's identity changed; the default allow list must follow"
grep -F "github-actions[bot] <github-actions[bot]@users.noreply.github.com>'" "$script" > /dev/null \
  || grep -F 'github-actions[bot] <github-actions[bot]@users.noreply.github.com>' "$script" > /dev/null \
  || fail "the default allow list lacks the upgrade job's identity"
ok "the default allow list holds the upgrade job's own identity"

# The step of the pull request job is a proof of this repository's model, with
# its kind and subject, and its make target runs the script the step runs.
root="$here/../.."
step='run: bash .ci-tool/tool/ci/check_commit_people.sh --pull-request'
grep -F "$step" "$root/.github/workflows/pull-request.yml" > /dev/null || fail "pull-request.yml no longer runs the check"
grep -E '^  check-commit-people: +\{.*kind: lint, subject: source' "$root/tool/support.yaml" > /dev/null || fail "tool/support.yaml lacks the check-commit-people proof with its kind and subject"
grep -A1 '^check-commit-people:' "$root/Makefile" | grep -F 'tool/ci/check_commit_people.sh --range' > /dev/null || fail "make check-commit-people does not run the check"
ok "the pull request step is a proof of the model, with its kind, subject and make target"

echo "check_commit_people_test: all cases pass"
