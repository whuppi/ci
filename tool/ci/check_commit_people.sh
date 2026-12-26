#!/usr/bin/env bash
# Catches what tools write by default: a tool as the author or the committer, or
# named in a trailer of the message. It is a convention check, not a control
# against a person who means to hide one, who deletes a line. A pull request's
# description is where tool use is told, and this check does not read it.
#
# The tools are the rows of tool/ai-tools.txt beside this script's tree. A name
# row is a whole name a tool writes, any case, never a word inside a longer
# name; in the disclosure trailers and `Generated with` lines, which name a tool
# and never a person, it is found as whole words.
#
# A package has two tracked files of its own:
#   tool/commit-people.conf       the switch, `check=on` or `check=off` (no file
#                                 is on), and optionally `since=<commit>`: that
#                                 commit and what is before it are not judged
#   tool/commit-people-allow.txt  people and bots that pass whatever the list
#                                 says, one exact `Name <address>` a line
# The hook reads both from the working tree. A range is judged by the copies of
# its base, so that a pull request does not switch the check off for itself by
# accident; a change to them applies after it is merged. One case reads the
# pull request's own: `since` when the base has no conf file yet, so that the
# first promotion of a package that just turned the rule on judges only what
# came after. The form of a pull request's own copies is checked too, and a
# malformed one exits 2.
#
# What is judged:
#   - the author and committer: the name against the list's names, the address
#     against its address patterns;
#   - the person trailers Co-authored-by, Signed-off-by, Reviewed-by,
#     Reported-by, Helped-by, Co-developed-by, Authored-by, Suggested-by,
#     Acked-by, Tested-by and On-behalf-of: the name and address the same way,
#     with a continuation line read as part of its trailer;
#   - the trailers Assisted-by, Generated-by and Generated-with, and a line that
#     starts `Generated with` (after any emoji or symbol): a value that is a
#     tool's full name, or begins with one followed by a separator;
#   - the address of a tool, in any line of the message.
# A tool named anywhere else in the message passes.
#
# Usage: check_commit_people.sh --range <base> <head>   (every commit of base..head)
#        check_commit_people.sh --pull-request <base sha> <head sha>   (the
#                                 workflow: the pull request's own commits, from
#                                 the merge commit checked out when it is one of
#                                 them; a range with no commit fails)
#        check_commit_people.sh --message <file>        (the commit-msg hook: the
#                                 identity git is about to write, and the message)
# Exit:  0 all commits pass or the switch is off, 1 a commit fails, 2 it cannot
#        be judged.
#
# Override for the offline test (check_commit_people_test.sh):
#   CHECK_PEOPLE_TOOLS   the list (default tool/ai-tools.txt of this tree)
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/capability_lib.sh"

# The bots every repository has, each exactly as their commits are written: the
# GitHub Actions bot by its account id, and without it, as the upgrade job
# (actions/upgrade-pr) and the release write it.
DEFAULT_ALLOW='github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>
github-actions[bot] <github-actions[bot]@users.noreply.github.com>
dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>'
SWITCH=tool/commit-people.conf
ALLOW=tool/commit-people-allow.txt

usage() {
  echo "usage: $0 --range <base> <head> | --pull-request <base> <head> | --message <file>" >&2
  exit 2
}
refuse() {
  echo "check_commit_people: $1" >&2
  exit 2
}

pull_request=""
case "${1:-}" in
  --pull-request)
    [ "$#" -eq 3 ] || usage
    mode=range base="$2" head="$3" pull_request=1
    git rev-parse --git-dir > /dev/null 2>&1 || refuse "run inside a git repository"
    for rev in "$base" "$head"; do
      git rev-parse -q --verify "$rev^{commit}" > /dev/null || refuse "no commit '$rev' in this clone"
    done
    # The checked-out merge commit of a pull request has the base tip first and
    # its head second, which is exactly what the pull request brings: an old base
    # sha, or a branch updated from its base, adds nothing to it.
    second="$(git rev-parse -q --verify 'HEAD^2' 2>/dev/null)" || second=""
    if [ "$second" = "$(git rev-parse "$head")" ]; then
      base="$(git rev-parse 'HEAD^1')" head="$second"
    fi
    ;;
  --range)
    [ "$#" -eq 3 ] || usage
    mode=range base="$2" head="$3"
    git rev-parse --git-dir > /dev/null 2>&1 || refuse "run inside a git repository"
    for rev in "$base" "$head"; do
      git rev-parse -q --verify "$rev^{commit}" > /dev/null || refuse "no commit '$rev' in this clone"
    done
    ;;
  --message)
    [ "$#" -eq 2 ] || usage
    mode=message message_file="$2"
    [ -f "$message_file" ] && [ -r "$message_file" ] || refuse "cannot read $message_file"
    top="$(git rev-parse --show-toplevel 2>/dev/null)" || refuse "run inside a git working tree"
    ;;
  *) usage ;;
esac

# package_file <commit or empty> <path>: sets content to the package's file, of
# the commit or, with none, of the working tree, and present to whether it is there.
package_file() {
  content="" present=""
  if [ -z "$1" ]; then
    [ -e "$top/$2" ] || return 0  # passes: the package keeps no such file
    [ -f "$top/$2" ] && [ -r "$top/$2" ] || refuse "cannot read $top/$2"
    content="$(cat "$top/$2")"
  else
    git cat-file -e "$1:$2" 2>/dev/null || return 0  # passes: that commit has no such file
    content="$(git show "$1:$2")" || refuse "cannot read $2 of $1"
  fi
  present=1
}

# malformed <file> <line or empty> <what is wrong>: refuses, naming the copy
# that `copy` describes and, for the base's, who can fix it.
malformed() {
  local at="$1" fix=""
  [ -z "$2" ] || at="$1 line $2"
  [ "$copy" != " (the base branch's copy)" ] || fix=". A maintainer fixes it on the base branch"
  refuse "$at$copy: $3$fix"
}

# parse_switch: reads content as the switch file and sets switch and since.
parse_switch() {
  local row line=0 rows=0 sinces=0
  while IFS= read -r row; do
    line=$((line + 1))
    row="${row%$'\r'}"
    case "$row" in
      "" | "#"*) ;;
      check=on | check=off)
        rows=$((rows + 1))
        [ "$rows" -eq 1 ] || malformed "$SWITCH" "$line" "a second check= row; the file holds one"
        switch="${row#check=}"
        ;;
      since=?*)
        sinces=$((sinces + 1))
        [ "$sinces" -eq 1 ] || malformed "$SWITCH" "$line" "a second since= row; the file holds one"
        since="${row#since=}"
        [[ "$since" =~ ^[0-9a-f]{7,40}$ ]] || malformed "$SWITCH" "$line" "since= takes a commit id, not '$since'"
        ;;
      *) malformed "$SWITCH" "$line" "a row is check=on, check=off or since=<commit>, not '$row'" ;;
    esac
  done <<< "$content"
  [ "$rows" -eq 1 ] || malformed "$SWITCH" "" "no row check=on or check=off"
}

# parse_allow: reads content as the allow file and adds its rows to allowed.
parse_allow() {
  local row line=0
  while IFS= read -r row; do
    line=$((line + 1))
    row="${row%$'\r'}"
    case "$row" in
      "" | "#"*) ;;
      *" <"*">") allowed="$allowed"$'\n'"$row" ;;
      *) malformed "$ALLOW" "$line" "a row is 'Name <address>', not '$row'" ;;
    esac
  done <<< "$content"
}

# The files that judge: the base's for a range, the working tree's for the hook.
rules_of="" copy=""
if [ "$mode" = range ]; then
  rules_of="$base" copy=" (the base branch's copy)"
  changed=""
  for file in "$SWITCH" "$ALLOW"; do
    at_base="$(git ls-tree "$base" -- "$file")"
    at_head="$(git ls-tree "$head" -- "$file")"
    [ "$at_base" = "$at_head" ] || changed="$changed $file"
  done
  if [ -n "$changed" ]; then
    echo "commit people: the base branch's copy of$changed was used, not the pull request's; the change applies after it is merged"
  fi
fi

switch=on since=""
package_file "$rules_of" "$SWITCH"
base_has_switch="$present"
[ -z "$present" ] || parse_switch
allowed="$DEFAULT_ALLOW"
package_file "$rules_of" "$ALLOW"
[ -z "$present" ] || parse_allow

# The pull request's own copies never judge it. Their form alone is checked, so
# that a broken file is not merged; a subshell keeps what they hold out.
if [ "$mode" = range ]; then
  copy=" (the pull request's copy)"
  package_file "$head" "$SWITCH"
  [ -z "$present" ] || (parse_switch)
  if [ -z "$base_has_switch" ] && [ -n "$present" ]; then
    # The base has no conf yet: only since= is taken from the pull request.
    since="$(sed -n 's/^since=\([0-9a-f]*\).*/\1/p' <<< "$content")"
    [ -z "$since" ] || echo "commit people: the base branch has no $SWITCH yet; since=$since of the pull request's copy is used"
  fi
  package_file "$head" "$ALLOW"
  [ -z "$present" ] || (parse_allow)
fi

if [ "$switch" = off ]; then
  echo "commit people: switched off by $SWITCH"
  exit 0  # passes: the package's tracked switch, which a maintainer merged, says off
fi

tools_file="${CHECK_PEOPLE_TOOLS:-$(ci_root)/tool/ai-tools.txt}"
[ -f "$tools_file" ] && [ -r "$tools_file" ] || refuse "cannot read the list $tools_file"

# The list: `name <pattern>` and `address <pattern>` rows; a line starting # is a comment.
names="" addresses=""
while IFS= read -r row || [ -n "$row" ]; do
  row="${row%$'\r'}"
  case "$row" in
    "" | "#"*) ;;
    "name "?*) names="$names${row#name }"$'\n' ;;
    "address "?*) addresses="$addresses${row#address }"$'\n' ;;
    *) refuse "$tools_file: a row is 'name <name>' or 'address <pattern>', not '$row'" ;;
  esac
done < "$tools_file"
[ -n "$names" ] && [ -n "$addresses" ] || refuse "$tools_file has no name row or no address row"

# alternatives <rows>: the rows as one extended regular expression's
# alternatives. A row is literal text in which `*` stands for any run of characters.
alternatives() {
  local escaped
  escaped="$(sed -e 's/[][\.^$+?(){}|]/\\&/g' -e 's/\*/.*/g' <<< "${1%$'\n'}")"
  printf '%s' "${escaped//$'\n'/|}"
}
tool_names="$(alternatives "$names")"
whole_name="^($tool_names)\$"
# A disclosure value is the tool: its full name, then the end or a separator.
# Never a word inside prose, so `cursor-based` and `Claude Dupont` pass.
disclosed="^[][[:space:]*_\`[]*($tool_names)(\$|[[:space:]]*[]()<:,;]|\.([[:space:]]|\$)|[[:space:]]+v?[0-9])"
whole_address="^($(alternatives "$addresses"))\$"

# matches <regular expression> <text>, any case.
matches() {
  local found=1
  shopt -s nocasematch
  if [[ "$2" =~ $1 ]]; then found=0; fi
  shopt -u nocasematch
  return "$found"
}
is_allowed() {  # "Name <address>", exactly
  [[ $'\n'"$allowed"$'\n' == *$'\n'"$1"$'\n'* ]]
}

# shell_quoted <text>: the text as one single-quoted word of a shell command.
shell_quoted() {
  printf "'%s'" "$(sed "s/'/'\\\\''/g" <<< "$1")"
}

bad=0

# tool_address <address>: whether it is a tool's, with or without a +tag.
tool_address() {
  local untagged
  matches "$whole_address" "$1" && return 0  # passes: the address is in the list
  [[ "$1" =~ ^([^@+]+)\+[^@]*(@.*)$ ]] || return 1
  untagged="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
  matches "$whole_address" "$untagged"
}

# offence <field> <value> <line or empty>: names it once, with the fix.
offence() {
  local field="$1" value="$2" line="$3" drop
  bad=1
  echo "::error::commit people: $label: the $field names a tool: $value" >&2
  if [ -z "$line" ]; then
    if [ "$mode" = message ]; then
      echo "  Set your own identity, then commit again without --author:" >&2
      echo "    git config user.name 'Your Name'; git config user.email you@example.com" >&2
      echo "    unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL" >&2
      echo "  When you amend a commit a tool authored:  git commit --amend --reset-author" >&2
    else
      echo "  With your own user.name and user.email configured, rewrite the last commit:" >&2
      echo "    git commit --amend --reset-author --no-edit --allow-empty" >&2
      echo "  or every commit of the range:" >&2
      echo "    git rebase $short_base --exec 'git commit --amend --reset-author --no-edit --allow-empty'" >&2
    fi
  elif [ "$mode" = message ]; then
    echo "  Delete that line from your message, then commit it again (add --amend if you were amending):" >&2
    echo "    git commit -m \"\$(grep -v -x -F -e $(shell_quoted "$line") $(shell_quoted "$message_file"))\"" >&2
  else
    drop="git log -1 --format=%B | grep -v -x -F -e $(shell_quoted "$line") | git commit --amend --allow-empty -F -"
    echo "  Delete that line from the last commit:" >&2
    echo "    $drop" >&2
    echo "  or from every commit of the range:" >&2
    echo "    git rebase $short_base --exec $(shell_quoted "$drop")" >&2
  fi
}

# identity <field> <name> <address> <line or empty>: an author, committer or person trailer.
identity() {
  local field="$1" name="$2" address="$3" line="$4" whole by_address=""
  whole="$name <$address>"
  is_allowed "$whole" && return 0  # passes: the package or GitHub's bots allow this exact identity
  tool_address "$address" && by_address=1
  if [ -n "$by_address" ] || matches "$whole_name" "$name"; then
    if [ "$address" = "$name" ]; then
      offence "$field" "$name" "$line"
    else
      offence "$field" "$whole" "$line"
    fi
    if [ -z "$by_address" ]; then
      if [ "$address" = "$name" ]; then
        echo "  If this is a person, write their address too, as '$name <address>';" >&2
        echo "  a maintainer then adds that exact line to $ALLOW on the base branch." >&2
      else
        echo "  If this is a person, a maintainer adds this line to $ALLOW on the base branch:" >&2
        echo "    $whole" >&2
      fi
    fi
  fi
}

# written_identity <field> <ident>: the identity as `git var` prints it, with the
# date and time zone after the address.
written_identity() {
  local ident="${2% * *}" address
  address="${ident##*<}"
  identity "$1" "${ident% <*}" "${address%>}" ""
}

# addresses_of <line>: a tool's address in any line of the message is a tool.
addresses_of() {
  local rest="$1" token seen=""
  while [[ "$rest" =~ ([^[:space:]\<\>\(\)\",\;]+@[^[:space:]\<\>\(\)\",\;]+) ]]; do
    token="${BASH_REMATCH[1]}"
    rest="${rest#*"$token"}"
    token="${token%.}"
    if tool_address "$token" && ! is_allowed "${1%% <*} <$token>" && [ -z "$seen" ]; then
      seen=1
      offence "line" "$1" "$1"
    fi
  done
}

# judge_line <line>: one unfolded line of a message.
judge_line() {
  local line="$1" key="" kind="" said value name address
  if [[ "$line" =~ ^([A-Za-z][A-Za-z-]*)[[:space:]]*:[[:space:]]*(.*)$ ]]; then
    key="$(printf '%s' "${BASH_REMATCH[1]}" | tr 'A-Z' 'a-z')"
    value="${BASH_REMATCH[2]}"
    case "$key" in
      co-authored-by | signed-off-by | reviewed-by | reported-by | helped-by | co-developed-by | authored-by | suggested-by | acked-by | tested-by | on-behalf-of) kind=person ;;
      assisted-by | generated-by | generated-with) kind=tool ;;
    esac
  fi
  if [ -z "$kind" ]; then
    said="${line#"${line%%[a-zA-Z]*}"}"
    shopt -s nocasematch
    case "$said" in "generated with "*) kind=line value="${said#* * }" ;; esac
    shopt -u nocasematch
  fi
  address=""
  if [[ "${value:-}" == *'<'*'>'* ]]; then
    address="${value#*<}"
    address="${address%%>*}"
  fi
  case "$kind" in
    person)
      if [ -n "$address" ]; then
        name="${value%%<*}"
        name="${name%"${name##*[![:space:]]}"}"
      else
        name="$value" address="$value"
      fi
      identity "$key trailer" "$name" "$address" "$line"
      ;;
    tool)
      is_allowed "$value" && return 0  # passes: the allow file names this exact value
      if matches "$disclosed" "$value" || { [ -n "$address" ] && tool_address "$address"; }; then
        offence "$key trailer" "$value" "$line"
      fi
      ;;
    line)
      if matches "$disclosed" "$value" || { [ -n "$address" ] && tool_address "$address"; }; then
        offence "'Generated with' line" "$line" "$line"
      else
        addresses_of "$line"
      fi
      ;;
    *) addresses_of "$line" ;;
  esac
}

# message_trailers <message>: judges every line, a continuation joined to its
# trailer as git reads it.
message_trailers() {
  local raw held="" trailer=""
  while IFS= read -r raw; do
    raw="${raw%$'\r'}"
    if [ -n "$trailer" ] && [[ "$raw" =~ ^[[:space:]]+[^[:space:]] ]]; then
      held="$held ${raw#"${raw%%[![:space:]]*}"}"
      continue
    fi
    [ -z "$held" ] || judge_line "$held"
    held="$raw" trailer=""
    [[ "$raw" =~ ^[A-Za-z][A-Za-z-]*[[:space:]]*: ]] && trailer=1
  done <<< "$1"
  [ -z "$held" ] || judge_line "$held"
}

# next_field: sets field to the first line of record and drops it from record.
next_field() {
  field="${record%%$'\n'*}"
  record="${record#*$'\n'}"
}

count=0
skipped=0
if [ "$mode" = range ]; then
  all="$(git rev-list --count "$base..$head")" || refuse "cannot list the commits of $base..$head"
  if [ -n "$pull_request" ] && [ "$all" -eq 0 ]; then
    echo "::error::commit people: $base..$head holds no commit, so nothing was judged" >&2
    exit 1
  fi
  older=()
  if [ -n "$since" ]; then
    git rev-parse -q --verify "$since^{commit}" > /dev/null || refuse "since=$since of $SWITCH is no commit of this clone"
    older=("^$since")
  fi
  total="$(git rev-list --count "$base..$head" ${older[@]+"${older[@]}"})" || refuse "cannot list the commits of $base..$head"
  skipped=$((all - total))
  short_base="$(git rev-parse --short "$base")"
  # One git process for the whole range: a promotion holds hundreds of commits.
  while IFS= read -r -d '' record; do
    count=$((count + 1))
    next_field
    label="commit $field"
    next_field
    name="$field"
    next_field
    identity author "$name" "$field" ""
    next_field
    name="$field"
    next_field
    identity committer "$name" "$field" ""
    message_trailers "$record"
  done < <(git log -z --reverse --no-show-signature --no-notes --format='%h%n%an%n%ae%n%cn%n%ce%n%B' "$base..$head" ${older[@]+"${older[@]}"})
  [ "$count" -eq "$total" ] || refuse "read $count of the $total commits of $base..$head"
else
  count=1
  label="the commit being made"
  author="$(git var GIT_AUTHOR_IDENT)" || refuse "git has no author identity to judge"
  committer="$(git var GIT_COMMITTER_IDENT)" || refuse "git has no committer identity to judge"
  written_identity author "$author"
  written_identity committer "$committer"
  # What git keeps of the message: not the diff below its own scissors line, and,
  # when the file is the editor's template, not the comment lines. `git commit -m`
  # and `-F` keep lines that start with #, so those are judged.
  kept="$(sed '/^# -\{24\} >8 -\{24\}$/,$d' "$message_file")"
  if grep -qE '^# (Please enter the commit message|Changes to be committed|On branch )' <<< "$kept"; then
    kept="$(git stripspace --strip-comments <<< "$kept")"
  fi
  message_trailers "$kept"
fi

if [ "$bad" -ne 0 ]; then
  echo "A commit is a person's: tool use belongs in the pull request's description." >&2
  exit 1
fi
if [ "$skipped" -gt 0 ]; then
  echo "commit people: $skipped commits are not newer than since=$since and were not judged"
fi
echo "commit people: $count checked, none names a tool as author, committer or trailer"
