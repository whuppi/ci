#!/usr/bin/env bash
# Checks that a person authors every commit: no tool is the author, the
# committer, or named in a trailer of the message. The person who commits
# answers for the change; a pull request's description is where tool use is told,
# and this check does not read it.
#
# The tools are the rows of tool/ai-tools.txt beside this script's tree. A name
# row is a whole name a tool writes, any case, never a word inside a longer
# name; in the disclosure trailers and `Generated with` lines, which name a tool
# and never a person, it is found as whole words.
#
# A package has two tracked files of its own:
#   tool/commit-people.conf       the switch: the one row `check=on` or
#                                 `check=off`; no file is on
#   tool/commit-people-allow.txt  people and bots that pass whatever the list
#                                 says, one exact `Name <address>` a line
# The hook reads both from the working tree. A range is judged by the copies of
# its base, never by its own, so that a pull request cannot switch the check off
# for itself; a change to them applies after it is merged. The form of a pull
# request's own copies is checked too, and a malformed one exits 2.
#
# What is judged:
#   - the author and committer: the name against the list's names, the address
#     against its address patterns;
#   - the trailers Co-authored-by, Signed-off-by, Reviewed-by, Reported-by and
#     Helped-by: the name and address the same way;
#   - the trailers Assisted-by, Generated-by and Generated-with, and a line that
#     starts `Generated with` (after any emoji or symbol): the list's names found
#     in the value.
# A tool named anywhere else in the message passes.
#
# Usage: check_commit_people.sh --range <base> <head>   (every commit of base..head)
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

# The bots every repository has, each exactly as GitHub writes its commits.
DEFAULT_ALLOW='github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>
dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>'
SWITCH=tool/commit-people.conf
ALLOW=tool/commit-people-allow.txt

usage() {
  echo "usage: $0 --range <base> <head> | $0 --message <file>" >&2
  exit 2
}
refuse() {
  echo "check_commit_people: $1" >&2
  exit 2
}

case "${1:-}" in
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

# parse_switch: reads content as the switch file and sets switch.
parse_switch() {
  local row line=0 rows=0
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
      *) malformed "$SWITCH" "$line" "the one row is check=on or check=off, not '$row'" ;;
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

switch=on
package_file "$rules_of" "$SWITCH"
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
in_a_value="(^|[^[:alnum:]_])($tool_names)(\$|[^[:alnum:]_])"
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
  matches "$whole_address" "$address" && by_address=1
  if [ -n "$by_address" ] || matches "$whole_name" "$name"; then
    offence "$field" "$whole" "$line"
    if [ -z "$by_address" ]; then
      echo "  If this is a person, a maintainer adds this line to $ALLOW on the base branch:" >&2
      echo "    $whole" >&2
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

# message_trailers <message>: judges every trailer and `Generated with` line.
message_trailers() {
  local line kind key said value name address
  while IFS= read -r line; do
    line="${line%$'\r'}"
    kind="" key=""
    shopt -s nocasematch
    case "$line" in
      co-authored-by:*) kind=person key="co-authored-by" ;;
      signed-off-by:*) kind=person key="signed-off-by" ;;
      reviewed-by:*) kind=person key="reviewed-by" ;;
      reported-by:*) kind=person key="reported-by" ;;
      helped-by:*) kind=person key="helped-by" ;;
      assisted-by:*) kind=tool key="assisted-by" ;;
      generated-by:*) kind=tool key="generated-by" ;;
      generated-with:*) kind=tool key="generated-with" ;;
      [[:space:]]*) ;;
      *)
        said="${line#"${line%%[a-zA-Z]*}"}"
        case "$said" in "generated with "*) kind=line ;; esac
        ;;
    esac
    shopt -u nocasematch
    value="${line#*:}"
    value="${value#"${value%%[![:space:]]*}"}"
    address=""
    if [[ "$value" == *'<'*'>'* ]]; then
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
        is_allowed "$value" && continue
        if matches "$in_a_value" "$value" || { [ -n "$address" ] && matches "$whole_address" "$address"; }; then
          offence "$key trailer" "$value" "$line"
        fi
        ;;
      line)
        if matches "$in_a_value" "$said"; then
          offence "'Generated with' line" "$line" "$line"
        fi
        ;;
    esac
  done <<< "$1"
}

# next_field: sets field to the first line of record and drops it from record.
next_field() {
  field="${record%%$'\n'*}"
  record="${record#*$'\n'}"
}

count=0
if [ "$mode" = range ]; then
  total="$(git rev-list --count "$base..$head")" || refuse "cannot list the commits of $base..$head"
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
  done < <(git log -z --reverse --no-show-signature --no-notes --format='%h%n%an%n%ae%n%cn%n%ce%n%B' "$base..$head")
  [ "$count" -eq "$total" ] || refuse "read $count of the $total commits of $base..$head"
else
  count=1
  label="the commit being made"
  author="$(git var GIT_AUTHOR_IDENT)" || refuse "git has no author identity to judge"
  committer="$(git var GIT_COMMITTER_IDENT)" || refuse "git has no committer identity to judge"
  written_identity author "$author"
  written_identity committer "$committer"
  # What git will keep of the message: not the diff below the scissors line of
  # `commit --verbose`, nor the comment lines.
  message_trailers "$(sed '/^. -* >8 -*$/,$d' "$message_file" | git stripspace --strip-comments)"
fi

if [ "$bad" -ne 0 ]; then
  echo "A person authors every commit; tool use belongs in the pull request's description." >&2
  exit 1
fi
echo "commit people: $count checked, each authored by a person"
