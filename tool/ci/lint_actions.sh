#!/usr/bin/env bash
# Checks this repository's own rules for how an action is built. Twenty
# rules, each a section that prints a "clean" line or every finding as
# <file>:<line>: <what>; the exit status is 1 when any rule has a finding, so
# one run shows everything that is wrong. The rules of the workflows and their
# logic are in tool/lint_workflows.sh, run beside this one. Paths and words that
# name a machine or a capability sit in this file's code only in the word list
# of the generic-code rule; the other rules read their paths from
# tool/ci/lint_data.txt at run time, and that rule proves the point for every
# other file.
#
#   1. every script has a test — each *.sh under actions/ has <name>_test.sh
#        beside it, or its name is written in the header of a *_test.sh beside
#        it as `Tests: a.sh b.sh`.
#   2. every test is beside its script — each *_test.sh has <name>.sh beside
#        it, or `# Tests: <path of the script>` as its line 2, and ends with the
#        line `echo "<file name without .sh>: all cases pass"`. `make test-tools`
#        runs every *_test.sh it finds, so a test is never left out of a list.
#   3. every row key is decided for the machine — each key of the second part
#        of tool/row_keys.txt (the read keys) is in exactly one of the lists
#        the script named by the lint data file's row-check-script line holds,
#        each written as a `for key in <keys>; do` line.
#   4. every capability is proven or excused — each folder under
#        actions/capabilities/ is used by a job of .github/workflows/checks.yml
#        (as ./actions/capabilities/<name> or ./ci/actions/capabilities/<name>,
#        or as a row key inside a row: value), or has a line
#        `<name><TAB><reason>` in tool/ci/unproven_capabilities.txt. A line for
#        a capability that a check of tool/support.yaml names, and a line with no reason, are findings.
#
#   5. every action folder has an action.yml — each folder directly under
#        actions/ (except capabilities) and under actions/capabilities/ holds
#        an action.yml; a folder of scripts alone is a place that belongs
#        beside the action that uses it, or in tool/ci/.
#   6. a switch key is its capability's folder name — in actions/row-setup and
#        actions/row-run, the first steps.row.outputs.<key> that the `if:` of a step
#        reads, when the step uses actions/capabilities/<folder>, is <folder>;
#        and a key of tool/row_keys.txt with the default false is a folder
#        name or starts with a folder name and a hyphen (the folder name with
#        its own qualifier). A key with another default is a value key and is
#        not checked.
#   7. no two scripts share a name — a *.sh that is not a test has a name no
#        other script under actions/ or tool/ has.
#   8. every input and output is described — each input and output of an
#        action.yml has a description, and its id is lower case (letters,
#        digits, hyphens and underscores, starting with a letter).
#   9. a long script has its reason — a *.sh over 300 lines has a line
#        `<path><TAB><reason>` in tool/ci/long_scripts.txt; a line for a script
#        that is not over 300 lines, or with no reason, is a finding.
#  10. a result goes through write_result — a script under actions/ names no
#        GITHUB_OUTPUT and writes no file by `>` or `>>` onto RESULT_FILE.
#  11. a doc names paths that exist — each `actions/...`, `tool/...`, `docs/...`
#        or `.github/...` path in backticks in README.md, CONTRIBUTING.md and
#        docs/*.md exists in this repository.
#  12. a script says what it does on line 2 — line 2 of a *.sh under actions/
#        and tool/ci/ is a comment sentence that does not begin with the file's
#        own name.
#  13. generic code names no capability or system — no word naming a
#        capability folder (read from actions/capabilities/ at run time) or a
#        system (this rule's own word list) appears, whole and case-blind and
#        in comments too, in the support tool's lib and bin, in
#        tool/ci/capability_lib.sh, in tool/ci/retry_run.sh, in
#        tool/lint_workflows.sh, in the scripts of tool/deploy/ and
#        tool/secrets/ (a data file beside them is read, not checked), or in
#        this file outside the word list line
#        itself. Such a name belongs in a model, in
#        a data file a rule reads, or in the capability's own folder.
#  14. a limit is declared in its block — every variable ending _LIMIT or
#        _PAUSE that a script under actions/ or tool/ci/ reads is declared on
#        one line, `: "${NAME:=<number>}"   # <reason>`, in that script or in
#        the <folder>_limits.sh beside it. A default with a number on such a name
#        anywhere else is a finding. The first argument of bounded and of
#        wait_until is a limit variable, never a literal: a *_LIMIT name, or a
#        lower-case local whose name ends in limit and which its file assigns
#        only from a positional parameter ("$4"). Under actions/ the
#        name starts with the folder's name in upper case and an underscore.
#  15. one declaration per name, and every declared name is read — a limit
#        name is declared once, in one file, and a script reads it.
#  16. one way to end a command — alarm and a bare timeout command are
#        findings; bounded is the one way.
#  17. every limit expires in a test — every declared _LIMIT name is set by a
#        *_test.sh beside the file that declares it.
#  18. a label is read from the table, never typed — no name of tool/labels.json
#        is quoted, or given after `label`, `labels`, `LABEL` or `--label`, in a
#        *.sh or *.yml under tool/ci/, actions/ or .github/workflows/, outside
#        a comment, a test or a data file. A script reads a label by its role
#        or its fact in the table.
#  19. host verification is never off — no `StrictHostKeyChecking` set to
#        `no`, `off` or `accept-new`, and no `UserKnownHostsFile` set to
#        `/dev/null`, in any case and with `=` or a space, in a tracked or new
#        file of the tree, except this file and the tests (*_test.sh), which
#        name them to prove they are absent. A connection verifies its host
#        against a recorded key.
#  20. a post-bearing action's input names no composite input — in
#        actions/**/action.yml, a step whose uses names an action of the lint
#        data file's post-actions line has no `${{ inputs.` in its `with:`:
#        the runner evaluates a nested action's post step with the outer
#        composite's inputs, which lack the values the action was given.
#  21. a call to a phone ends with its limit — in a script under actions/ or
#        tool/, a command that a phone-command line of the lint data file
#        matches runs under bounded or bounded_out, never on its own. Captured
#        in $(…) it runs under bounded_out: bounded ends the command, and a
#        process the command leaves behind still holds the caller's pipe. That
#        goes for a function too that calls bounded and does not send its output
#        to a file; it is known in the scripts of its folder, and one of
#        tool/ci/ in every script. A line that ends in a backslash is read with
#        the next one, and the finding names the first. tool/secrets/ is not
#        read: bounded_out keeps the output in a file until the command has
#        ended, and a secret is never written to one.
#
# Rules 14 to 18 and 21 do not scan this file: it names the words they look for.
#
# Files are read from git (tracked and new files that are not ignored), so a
# script that is not added yet is linted too. Rules 6 and 8 need yq and the
# lint refuses to run without it, since a switch key and a described input are
# read from the YAML, never by pattern.
#
# Usage: lint_actions.sh [root]    (default: the git top level)
set -uo pipefail

if [ "$#" -gt 1 ]; then
  echo "usage: lint_actions.sh [root]" >&2
  exit 2
fi
if [ "$#" -eq 1 ]; then
  root="$1"
else
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "lint_actions: run inside a git repo or give a root" >&2; exit 2; }
fi
cd "$root" || { echo "lint_actions: cannot enter $root" >&2; exit 2; }

if ! command -v yq >/dev/null 2>&1; then
  echo "lint_actions: yq is required to read the run: blocks (brew install yq / snap install yq)" >&2
  exit 2
fi

status=0
section_found=0

begin() {  # title
  echo "── $1 ──"
  section_found=0
}

finding() {  # file line what
  printf '  %s:%s: %s\n' "$1" "$2" "$3" >&2
  section_found=1
  status=1
}

end_section() {  # what is clean
  if [ "$section_found" -eq 0 ]; then
    echo "  clean — $1"
  fi
}

# Every file of the repository that git tracks or would add, deleted ones out.
all_files=()
while IFS= read -r f; do
  [ -f "$f" ] && all_files+=("$f")
done < <(git ls-files --cached --others --exclude-standard)

# ── 1. every script has a test ────────────────────────────────────────
begin "every script under actions/ has a test"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*.sh) ;; *) continue ;; esac
  case "$f" in *_test.sh) continue ;; esac
  name="${f##*/}"
  dir="${f%/*}"
  [ -f "$dir/${name%.sh}_test.sh" ] && continue  # passes: a script with a test beside it is covered
  covered=0
  for t in "$dir"/*_test.sh; do
    [ -f "$t" ] || continue  # passes: a pattern that matched no test
    listed=$(sed -n -E 's/^#[[:space:]]*Tests:[[:space:]]*(.*)$/\1/p' "$t")
    case " $listed " in *" $name "*) covered=1 ;; esac
  done
  if [ "$covered" -eq 0 ]; then
    finding "$f" 1 "no ${name%.sh}_test.sh beside it, and no *_test.sh beside it lists it as 'Tests: $name'"
  fi
done
end_section "every script has a test beside it"

# ── 2. every test is beside its script and closes ────────────────────
begin "every *_test.sh is beside its script or names it on line 2, and ends with its closing line"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in *_test.sh) ;; *) continue ;; esac
  name="${f##*/}"
  case "$f" in */*) dir="${f%/*}" ;; *) dir=. ;; esac
  base="${name%_test.sh}"
  line2="$(sed -n 2p "$f")"
  tested=""
  case "$line2" in "# Tests: "*) tested="${line2#\# Tests: }" ;; esac
  if [ ! -f "$dir/$base.sh" ] && [ -z "$tested" ]; then
    finding "$f" 1 "no $base.sh beside it, and line 2 is not '# Tests: <path of the script>'"
  fi
  for word in $tested; do
    [ -f "$word" ] || [ -f "$dir/$word" ] || finding "$f" 2 "its Tests line names $word, which does not exist"
  done
  last="$(awk 'NF { l = $0 } END { print l }' "$f")"
  [ "$last" = "echo \"${name%.sh}: all cases pass\"" ] || finding "$f" 1 "does not end with: echo \"${name%.sh}: all cases pass\""
done
end_section "every test is beside its script or names it, and closes"

# ── 3. every row key is decided for the machine ───────────────────────
begin "every read key of tool/row_keys.txt is decided in the row check script"
keys_file=tool/row_keys.txt
data_file=tool/ci/lint_data.txt
data_value() {  # name: the value of a line of the data file
  [ -f "$data_file" ] || return 0  # passes: a missing data file is a finding of its own below
  awk -F'\t' -v k="$1" '$0 !~ /^#/ && $1 == k { print $2; exit }' "$data_file"
}
if [ ! -f "$keys_file" ]; then
  finding "$keys_file" 1 "missing"
elif [ ! -f "$data_file" ]; then
  finding "$data_file" 1 "missing; the rules read their machine-facing names from it"
else
  check_file="$(data_value row-check-script)"
  if [ -z "$check_file" ]; then
    finding "$data_file" 1 "no row-check-script line"
    check_file=
  fi
fi
if [ -n "${check_file:-}" ]; then
  if [ ! -f "$check_file" ]; then
    finding "$check_file" 1 "missing"
  else
    lists=()
    while IFS= read -r l; do lists+=("$l"); done < <(sed -n -E 's/^[[:space:]]*for key in (.*); do[[:space:]]*$/\1/p' "$check_file")
    # The second part is the second run of key lines that follows a comment.
    while IFS=$'\t' read -r lineno key; do
      [ -n "$key" ] || continue
      holders=0
      i=0
      while [ "$i" -lt "${#lists[@]}" ]; do
        case " ${lists[$i]} " in *" $key "*) holders=$((holders + 1)) ;; esac
        i=$((i + 1))
      done
      if [ "$holders" -eq 0 ]; then
        finding "$keys_file" "$lineno" "key $key is in none of the lists of $check_file"
      elif [ "$holders" -gt 1 ]; then
        finding "$keys_file" "$lineno" "key $key is in $holders lists of $check_file, it must be in exactly one"
      fi
    done < <(awk '
      /^[[:space:]]*#/ { comment = 1; next }
      /^[[:space:]]*$/ { next }
      { if (comment) { part++; comment = 0 } if (part == 2) { sub(/^\+/, "", $1); print NR "\t" $1 } }
    ' "$keys_file")
  fi
fi
end_section "every read key is in exactly one list"

# ── 4. every capability is proven or excused ──────────────────────────
begin "every capability is proven by a job or excused with a reason"
excuses=tool/ci/unproven_capabilities.txt
# The model is the one home of what a check runs: a capability is proven when a
# check of tool/support.yaml names it in its keys (at any depth, a world's
# values too), by its own key or a key that starts with its name and a dash, so a
# floor key proves the capability it floors. `make support` keeps the generated rows true to it.
keys=""
if [ -f tool/support.yaml ]; then
  keys=$(yq -r '[.. | .keys? | select(. != null) | keys | .[]] | unique | .[]' tool/support.yaml 2>/dev/null) || keys=""
fi
caps=()
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/capabilities/*/action.yml) ;; *) continue ;; esac
  rest="${f#actions/capabilities/}"
  caps+=("${rest%%/*}")
done
proven_list=""
for cap in ${caps[@]+"${caps[@]}"}; do
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    if [ "$key" = "$cap" ] || [ "${key#"$cap"-}" != "$key" ]; then
      proven_list="$proven_list $cap"
      break
    fi
  done <<<"$keys"
done
excused_list=""
if [ -f "$excuses" ]; then
  n=0
  while IFS= read -r eline || [ -n "$eline" ]; do
    n=$((n + 1))
    case "$eline" in "" | "#"*) continue ;; esac
    name="${eline%%$'\t'*}"
    reason=""
    case "$eline" in *$'\t'*) reason="${eline#*$'\t'}" ;; esac
    excused_list="$excused_list $name"
    if [ -z "${reason//[[:space:]]/}" ]; then
      finding "$excuses" "$n" "$name has no reason"
    fi
    case " $proven_list " in
      *" $name "*) finding "$excuses" "$n" "$name is proven by a check of tool/support.yaml; remove its line" ;;
    esac
  done <"$excuses"
fi
for cap in ${caps[@]+"${caps[@]}"}; do
  case " $proven_list " in *" $cap "*) continue ;; esac
  case " $excused_list " in *" $cap "*) continue ;; esac
  finding "actions/capabilities/$cap" 1 "no check of tool/support.yaml names it and $excuses has no line for it"
done
end_section "every capability has a job or a reason"

# ── 5. every action folder has an action.yml ─────────────────────────
begin "every folder directly under actions/ and actions/capabilities/ has an action.yml"
action_dirs=""
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in
    actions/capabilities/*/*) rest="${f#actions/capabilities/}"; dir="actions/capabilities/${rest%%/*}" ;;
    actions/capabilities/*) continue ;;
    actions/*/*) rest="${f#actions/}"; dir="actions/${rest%%/*}" ;;
    *) continue ;;
  esac
  case " $action_dirs " in *" $dir "*) ;; *) action_dirs="$action_dirs $dir" ;; esac
done
for dir in $action_dirs; do
  [ "$dir" = actions/capabilities ] && continue
  case " ${all_files[*]} " in
    *" $dir/action.yml "*) ;;
    *) finding "$dir" 1 "no action.yml in this folder; a folder of scripts or fixtures belongs beside the action that uses it, or in tool/ci/" ;;
  esac
done
end_section "every action folder has an action.yml"

# ── 6. a switch key is its capability's folder name ───────────────────
begin "every switch key is the folder name of its capability"
folders=""
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/capabilities/*/action.yml) rest="${f#actions/capabilities/}"; folders="$folders ${rest%%/*}" ;; esac
done
for f in actions/row-setup/action.yml actions/row-run/action.yml; do
  case " ${all_files[*]} " in *" $f "*) ;; *) continue ;; esac
  rows=$(yq '(.runs.steps // [])[] | select(has("uses") and has("if")) | ((.if | line) | tostring) + "\t" + .uses + "\t" + .if' "$f" 2>/dev/null) || continue
  [ -n "$rows" ] || continue
  while IFS=$'\t' read -r line uses cond; do
    case "$uses" in */actions/capabilities/*@*) ;; *) continue ;; esac
    folder="${uses#*/actions/capabilities/}"
    folder="${folder%%@*}"
    if [[ "$cond" =~ steps\.row\.outputs\.([a-z0-9-]+) ]]; then
      key="${BASH_REMATCH[1]}"
      [ "$key" = "$folder" ] || finding "$f" "$line" "the if of a step that uses capabilities/$folder reads steps.row.outputs.$key first; the switch key must be $folder"
    fi
  done <<<"$rows"
done
if [ -f tool/row_keys.txt ]; then
  n=0
  while IFS=$'\t' read -r key default; do
    n=$((n + 1))
    [ "$default" = false ] || continue
    key="${key#+}"
    is_folder=0
    for folder in $folders; do
      case "$key" in "$folder" | "$folder"-*) is_folder=1 ;; esac
    done
    [ "$is_folder" -eq 1 ] || finding tool/row_keys.txt "$n" "key $key has the default false but is not a capability folder name and does not start with one and a hyphen"
  done < tool/row_keys.txt
fi
end_section "every switch key is a folder name"

# ── 7. no two scripts share a name ───────────────────────────────────
begin "no two scripts under actions/ and tool/ share a name"
names=""
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*.sh | tool/*.sh) ;; *) continue ;; esac
  case "$f" in *_test.sh) continue ;; esac
  names="$names${f##*/}"$'\t'"$f"$'\n'
done
dups=$(printf '%s' "$names" | awk -F'\t' '{ if ($1 in first) print $2 "\t" first[$1]; else first[$1] = $2 }')
while IFS=$'\t' read -r dup first; do
  [ -n "$dup" ] || continue
  finding "$dup" 1 "the name is also the name of $first"
done <<<"$dups"
end_section "every script has a name of its own"

# ── 8. every input and output is described ────────────────────────────
begin "every input and output of an action.yml has a description and a lower-case id"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*/action.yml) ;; *) continue ;; esac
  for kind in inputs outputs; do
    rows=$(yq ".$kind // {} | to_entries | .[] | ((.key | line) | tostring) + \"\\t\" + (.key | tostring) + \"\\t\" + (((.value // {}) | has(\"description\")) | tostring)" "$f" 2>/dev/null) || continue
    [ -n "$rows" ] || continue
    while IFS=$'\t' read -r line id described; do
      [ -n "$id" ] || continue
      [[ "$id" =~ ^[a-z][a-z0-9_-]*$ ]] || finding "$f" "$line" "$kind id $id is not lower case letters, digits, hyphens and underscores"
      [ "$described" = true ] || finding "$f" "$line" "$kind $id has no description"
    done <<<"$rows"
  done
done
end_section "every input and output is described"

# ── 9. a long script has its reason ──────────────────────────────────
begin "every script over 300 lines has a reason in tool/ci/long_scripts.txt"
allow=tool/ci/long_scripts.txt
listed=""
if [ -f "$allow" ]; then
  n=0
  while IFS= read -r l || [ -n "$l" ]; do
    n=$((n + 1))
    case "$l" in "" | "#"*) continue ;; esac
    path="${l%%$'\t'*}"
    reason=""
    case "$l" in *$'\t'*) reason="${l#*$'\t'}" ;; esac
    listed="$listed $path"
    if [ -z "${reason//[[:space:]]/}" ]; then
      finding "$allow" "$n" "$path has no reason"
    fi
    if [ ! -f "$path" ]; then
      finding "$allow" "$n" "$path does not exist"
    elif [ "$(( $(wc -l < "$path") ))" -le 300 ]; then
      finding "$allow" "$n" "$path is not over 300 lines; remove its line"
    fi
  done <"$allow"
fi
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in *.sh) ;; *) continue ;; esac
  case "$f" in *_test.sh) continue ;; esac
  count=$(( $(wc -l < "$f") ))
  [ "$count" -gt 300 ] || continue
  case " $listed " in *" $f "*) ;; *) finding "$f" 1 "has $count lines, over 300, and $allow has no line for it" ;; esac
done
end_section "every long script has a reason"

# ── 10. a result goes through write_result ────────────────────────────
begin "no script under actions/ writes a result by hand"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*.sh) ;; *) continue ;; esac
  case "$f" in *_test.sh) continue ;; esac
  hits=$(grep -nE '^[^#]*(GITHUB_OUTPUT|>>?[[:space:]]*"?\$\{?RESULT_FILE)' "$f" || true)
  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    finding "$f" "${hit%%:*}" "writes a result by hand; call write_result from tool/ci/capability_lib.sh"
  done <<<"$hits"
done
end_section "every result goes through write_result"

# ── 11. a doc names paths that exist ──────────────────────────────────
begin "every path a doc names in backticks exists"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in README.md | CONTRIBUTING.md | docs/*.md) ;; *) continue ;; esac
  hits=$(grep -noE '`(actions|tool|hooks|\.github)/[A-Za-z0-9_./-]+`' "$f" || true)
  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    line="${hit%%:*}"
    path="${hit#*:}"
    path="${path//\`/}"
    path="${path%/}"
    found=0
    for g in ${all_files[@]+"${all_files[@]}"}; do
      case "$g" in "$path" | "$path"/*) found=1; break ;; esac
    done
    [ "$found" -eq 1 ] || finding "$f" "$line" "names $path, which does not exist"
  done <<<"$hits"
done
end_section "every path a doc names exists"

# ── 12. a script says what it does on line 2 ──────────────────────────
begin "line 2 of every script under actions/ and tool/ci/ says what it does"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*.sh | tool/ci/*.sh) ;; *) continue ;; esac
  case "$f" in *_test.sh) continue ;; esac
  name="${f##*/}"
  line2="$(sed -n 2p "$f")"
  case "$line2" in
    "# "*) ;;
    *) finding "$f" 2 "line 2 is not a comment sentence"; continue ;;
  esac
  rest="${line2#\# }"
  case "$rest" in
    "$name"* | "${name%.sh}"* | shellcheck*) finding "$f" 2 "line 2 begins with the file's own name or a directive; say what the script does" ;;
  esac
done
end_section "every script says what it does on line 2"

# ── 13. generic code names no capability or system ──────────────────
begin "generic code names no capability and no system"
agnostic_words="ios iphone macos android windows linux ubuntu simctl xcode xcrun"
cap_words=""
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/capabilities/*/action.yml) rest="${f#actions/capabilities/}"; cap_words="$cap_words ${rest%%/*}" ;; esac
done
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in
    tool/support_matrix/lib/* | tool/support_matrix/bin/* | tool/ci/capability_lib.sh | tool/ci/wait_lib.sh | tool/ci/lint_actions.sh | tool/ci/retry_run.sh | tool/lint_workflows.sh | tool/deploy/*.sh | tool/secrets/*.sh) ;;
    *) continue ;;
  esac
  low="$(mktemp)" || { finding "$f" 1 "cannot make a temp file to read the words"; continue; }
  # Underscores break words so an override variable names its system as loudly
  # as prose does; the line defining this rule's own list is exempt.
  awk -v exempt="$f" '
    exempt ~ /lint_actions\.sh$/ && /^agnostic_words=/ { print ""; next }
    { print }
  ' "$f" | tr 'A-Z_' 'a-z ' > "$low"
  for word in $cap_words $agnostic_words; do
    while IFS= read -r hit; do
      [ -n "$hit" ] || continue
      finding "$f" "${hit%%:*}" "names the word \"$word\"; generic code does not know a capability or a system — such a name belongs in a model, in a data file a rule reads, or in the capability's own folder"
    done < <(grep -nE "(^|[^a-z0-9])${word}([^a-z0-9]|$)" "$low" || true)
  done
  rm -f "$low"
done
end_section "generic code names no capability and no system"

# Rules 14 to 17 read the limits of every script they check: the declared
# lines, the reads and the calls of bounded and wait_until, one line each.
# Scripts under actions/ and tool/ci/ only; the test files are where a limit
# is set, not where it is declared.
limit_scripts=()
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*.sh | tool/ci/*.sh) ;; *) continue ;; esac
  case "$f" in *_test.sh | tool/ci/lint_actions.sh) continue ;; esac
  limit_scripts+=("$f")
done

# ── 14. a limit is declared in its block ──────────────────────────────
begin "every limit a script reads is declared in its block, with a number and a reason"
limit_dir=$(mktemp -d) || { echo "lint_actions: cannot make a temp folder" >&2; exit 2; }
decls="$limit_dir/decls"
reads="$limit_dir/reads"
: > "$decls"
: > "$reads"
block_re='^: "\$\{([A-Z][A-Z0-9_]*_(LIMIT|PAUSE)):=([0-9]+(\.[0-9]+)?)\}"[[:space:]]+#[[:space:]]*[^[:space:]]'
default_re='\$\{([A-Z][A-Z0-9_]*_(LIMIT|PAUSE)):[-=][0-9]'
read_re='\$\{?([A-Z][A-Z0-9_]*_(LIMIT|PAUSE))([^A-Za-z0-9_]|$)'
call_re='(^[[:space:]]*|[;&|({!][[:space:]]*|[[:space:]](then|do|else)[[:space:]]+)(\$\()?(bounded_out|bounded|wait_until)[[:space:]]+"?([^"[:space:]]*)'
arg_re='^\$\{?[A-Z][A-Z0-9_]*_LIMIT\}?$'
# local_limit <file> <arg>: true when arg is a lower-case local whose name ends
# in limit and whose every assignment in the file takes a positional parameter.
local_limit() {
  local f="$1" arg="$2" name
  [[ "$arg" =~ ^\$\{?([a-z_]*limit)\}?$ ]] || return 1
  name="${BASH_REMATCH[1]}"
  grep -qE "(^|[^A-Za-z0-9_])${name}=" "$f" || return 1
  [ -z "$(grep -E "(^|[^A-Za-z0-9_])${name}=" "$f" | grep -vE "(^|[^A-Za-z0-9_])${name}=\"\\\$\{?[0-9]+\}?\"")" ]
}
for f in ${limit_scripts[@]+"${limit_scripts[@]}"}; do
  ln=0
  while IFS= read -r line || [ -n "$line" ]; do
    ln=$((ln + 1))
    trimmed="${line#"${line%%[![:space:]]*}"}"
    case "$trimmed" in "" | "#"*) continue ;; esac
    if [[ "$line" =~ $block_re ]]; then
      printf '%s\t%s\t%s\n' "${BASH_REMATCH[1]}" "$f" "$ln" >> "$decls"
      continue
    fi
    if [[ "$line" =~ $default_re ]]; then
      finding "$f" "$ln" "${BASH_REMATCH[1]} has a default outside the block form; declare it as one line with its number and reason"
      continue
    fi
    rest="$line"
    while [[ "$rest" =~ $read_re ]]; do
      printf '%s\t%s\t%s\n' "${BASH_REMATCH[1]}" "$f" "$ln" >> "$reads"
      rest="${rest#*"${BASH_REMATCH[0]}"}"
    done
    rest="$line"
    while [[ "$rest" =~ $call_re ]]; do
      cmd="${BASH_REMATCH[4]}"
      arg="${BASH_REMATCH[5]}"
      whole="${BASH_REMATCH[0]}"
      if ! [[ "$arg" =~ $arg_re ]] && ! local_limit "$f" "$arg"; then
        finding "$f" "$ln" "$cmd's first argument is not a limit variable"
      fi
      rest="${rest#*"$whole"}"
    done
  done < "$f"
done
while IFS=$'\t' read -r name df dl; do
  case "$df" in actions/*) ;; *) continue ;; esac
  folder="${df%/*}"
  folder="${folder##*/}"
  prefix="$(printf '%s' "$folder" | tr 'a-z-' 'A-Z_')_"
  case "$name" in "$prefix"*) ;; *) finding "$df" "$dl" "$name does not start with $prefix, the folder's name in upper case" ;; esac
done < "$decls"
while IFS=$'\t' read -r name rf rl; do
  dir="${rf%/*}"
  shared_name="$(printf '%s' "${dir##*/}" | tr '-' '_')_limits.sh"
  declared=0
  while IFS=$'\t' read -r dn df _; do
    [ "$dn" = "$name" ] || continue
    if [ "$df" = "$rf" ] || [ "$df" = "$dir/$shared_name" ]; then declared=1; fi
  done < "$decls"
  [ "$declared" -eq 1 ] || finding "$rf" "$rl" "reads $name, which no block in this file or in $shared_name beside it declares"
done < "$reads"
end_section "every limit a script reads is declared in its block"

# ── 15. one declaration per name, and every declared name is read ─────
begin "every limit name is declared once, and a script reads it"
for name in $(cut -f1 "$decls" | sort -u); do
  count=$(awk -F'\t' -v n="$name" '$1 == n' "$decls" | wc -l | tr -d ' ')
  read_by=$(awk -F'\t' -v n="$name" '$1 == n' "$reads" | wc -l | tr -d ' ')
  while IFS=$'\t' read -r dn df dl; do
    [ "$dn" = "$name" ] || continue
    [ "$count" -eq 1 ] || finding "$df" "$dl" "$name is declared $count times; declare it once, in one file"
    [ "$read_by" -ge 1 ] || finding "$df" "$dl" "$name is declared, and no script reads it"
  done < "$decls"
done
end_section "every limit name is declared once and read"

# ── 16. one way to end a command ──────────────────────────────────────
begin "a command is ended by bounded, not by alarm or a bare timeout"
alarm_re='(^|[^A-Za-z0-9_])alarm([^A-Za-z0-9_]|$)'
timeout_re='(^[[:space:]]*(sudo[[:space:]]+)?|[;&|({!][[:space:]]*|[[:space:]](then|do|else|exec|sudo)[[:space:]]+)(\$\()?timeout[[:space:]]+'
for f in ${limit_scripts[@]+"${limit_scripts[@]}"}; do
  ln=0
  while IFS= read -r line || [ -n "$line" ]; do
    ln=$((ln + 1))
    trimmed="${line#"${line%%[![:space:]]*}"}"
    case "$trimmed" in "" | "#"*) continue ;; esac
    if [[ "$line" =~ $alarm_re ]]; then finding "$f" "$ln" "alarm ends a command; bounded is the one way"; fi
    if [[ "$line" =~ $timeout_re ]]; then finding "$f" "$ln" "a bare timeout command ends a command; bounded is the one way"; fi
  done < "$f"
done
end_section "every command is ended by bounded"

# ── 17. every limit expires in a test ─────────────────────────────────
begin "every declared _LIMIT name is set by a *_test.sh beside the file that declares it"
while IFS=$'\t' read -r name df dl; do
  case "$name" in *_LIMIT) ;; *) continue ;; esac
  dir="${df%/*}"
  tested=0
  for t in "$dir"/*_test.sh; do
    [ -f "$t" ] || continue  # passes: a pattern that matched no test
    if grep -qE "(^|[^A-Za-z0-9_])${name}=" "$t"; then tested=1; break; fi
  done
  [ "$tested" -eq 1 ] || finding "$df" "$dl" "$name is declared, and no *_test.sh beside it sets it"
done < "$decls"
end_section "every declared _LIMIT name is set by a test"
rm -rf "$limit_dir"

# ── 18. a label is read from the table, never typed ───────────────────
begin "a label is read from tool/labels.json, never typed in a script or a workflow"
label_names="$(jq -r '.[].name' tool/labels.json)"
while IFS= read -r label_name; do
  [ -n "$label_name" ] || continue
  label_pat="(['\"\`]${label_name}['\"\`]|(label|labels|LABEL|--label)[][[:space:]:=]+${label_name}([^A-Za-z0-9_-]|\$))"
  for f in ${all_files[@]+"${all_files[@]}"}; do
    case "$f" in tool/ci/lint_actions.sh) continue ;; esac
    case "$f" in tool/ci/*|actions/*|.github/workflows/*) ;; *) continue ;; esac
    case "$f" in *_test.sh) continue ;; *.sh|*.yml) ;; *) continue ;; esac
    while IFS=: read -r line_no rest; do
      [ -n "$line_no" ] || continue
      trimmed="${rest#"${rest%%[![:space:]]*}"}"
      case "$trimmed" in '#'*) continue ;; esac
      finding "$f" "$line_no" "names the label $label_name in code: read it from tool/labels.json by its role or its fact"
    done < <(grep -nE "$label_pat" "$f" || true)
  done
done <<< "$label_names"
end_section "a label is read from tool/labels.json, never typed in a script or a workflow"

# ── 19. host checking is never off ────────────────────────────────────
begin "no connection turns host verification off: no StrictHostKeyChecking=no, off or accept-new, no UserKnownHostsFile=/dev/null, in the tree"
verify_off_re='StrictHostKeyChecking[[:space:]=]+(no|off|accept-new)([^A-Za-z-]|$)|UserKnownHostsFile[[:space:]=]+/dev/null([^A-Za-z0-9_./-]|$)'
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in tool/ci/lint_actions.sh | *_test.sh) continue ;; esac
  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    finding "$f" "${hit%%:*}" "turns host verification off (StrictHostKeyChecking=no, off or accept-new, or UserKnownHostsFile=/dev/null): verify the host against a recorded key, with StrictHostKeyChecking=yes and a known_hosts file"
  done < <(grep -n -i -E "$verify_off_re" "$f" || true)
done
end_section "no connection turns host verification off"

# ── 20. a post-bearing action's input names no composite input ────────
begin "a post-bearing action's with: names no inputs. of the enclosing composite"
post_actions="$(data_value post-actions)"
if [ -z "$post_actions" ]; then
  finding "$data_file" 1 "no post-actions line"
else
  for f in ${all_files[@]+"${all_files[@]}"}; do
    case "$f" in actions/*/action.yml) ;; *) continue ;; esac
    rows=$(yq -r '.runs.steps[] | select(has("uses") and has("with")) | .uses as $u | .with | to_entries[] | select(((.value | tostring) | contains("${{ inputs."))) | [((.value | line) | tostring), $u, .key] | @tsv' "$f" 2>/dev/null) || continue
    while IFS=$'\t' read -r line uses key; do
      [ -n "$uses" ] || continue
      base="${uses%%@*}"
      for action in $post_actions; do
        [ "$base" = "$action" ] || continue
        finding "$f" "$line" "with.$key of the post-bearing action $action is computed from inputs.; the runner evaluates a nested post step with the outer composite's inputs, so it is empty at post: write it to GITHUB_ENV in a main step and read env.<NAME>"
      done
    done <<<"$rows"
  done
fi
end_section "every post-bearing action's input is fixed before the composite's inputs leave scope"

# ── 21. a call to a phone ends with its limit ─────────────────────────
begin "a call to a phone ends with its limit, and a captured one under bounded_out"
# Every script is read twice: first for the functions that call bounded, then for
# the calls. The program prints the file, the line and what is wrong.
phone_calls='
  # A call starts a line, or follows one of ; | & ( { ! or a word such as then,
  # with any settings in front of it: NAME=value bounded ...
  BEGIN {
    patterns = ENVIRON["PHONE_PATTERNS"]
    sets = "([A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|[^ \t\"]*)[ \t]+)*"
    start = "(^[ \t]*|[;|&({!][ \t]*|(^|[ \t;])(then|do|else|if|while|until)[ \t]+)" sets
    captured = "[$][(][ \t]*" sets
    count = split(patterns, one, "\n")
    for (i = 1; i <= count; i++) if (one[i] != "") phone = phone (phone == "" ? "" : "|") one[i]
  }
  function folder(name) { sub(/\/[^\/]*$/, "", name); return name }
  # Whether the text holds a bounded call that is not captured itself, and that
  # prints where its caller prints.
  function prints(text) {
    gsub(captured "bounded[ \t]", "$(X ", text)
    if (!match(text, start "bounded[ \t]")) return 0
    text = substr(text, RSTART + RLENGTH)
    gsub(/2>&1|>&2|2>+[ \t]*[^ \t;|&)]+/, "", text)
    return index(text, ">") == 0
  }
  function learn(text,   name, deep) {
    if (body == "") {
      if (!match(text, /^[ \t]*[A-Za-z_][A-Za-z0-9_]*[(][)][ \t]*[{]/)) return
      match(text, /^[ \t]*/)
      deep = RLENGTH
      name = substr(text, deep + 1)
      sub(/[(].*/, "", name)
      sub(/^[^{]*[{]/, "", text)
      if (prints(text)) known[folder(file), name] = 1
      if (!match(text, /[}][ \t]*(#.*)?$/)) { body = name; edge = deep }
      return
    }
    match(text, /^[ \t]*/)
    if (RLENGTH <= edge && match(text, /^[ \t]*[}]/)) { body = ""; return }
    if (prints(text)) known[folder(file), body] = 1
  }
  function say(at, what) { print file "\t" at "\t" what }
  function judge(text, at,   key, part) {
    if (match(text, captured "bounded[ \t]"))
      say(at, "a captured bounded call waits for every process the command leaves behind: write $(bounded_out ...)")
    for (key in known) {
      split(key, part, SUBSEP)
      if (part[1] != folder(file) && part[1] != "tool/ci") continue
      if (match(text, captured part[2] "([ \t)]|$)"))
        say(at, "a captured call of " part[2] ", which calls bounded, waits for every process the command leaves behind: call a function that uses bounded_out")
    }
    if (match(text, start "(" phone ")"))
      say(at, "a call to a phone has no limit: run it under bounded, and a captured one under bounded_out")
  }
  function whole(text, at) {
    if (match(text, /^[ \t]*(#|$)/)) return
    # A word in single quotes is text, not a call.
    gsub("\047[^\047]*\047", "\"\"", text)
    if (turn == 1) learn(text)
    else judge(text, at)
  }
  FNR == 1 {
    if (held != "") whole(held, first)
    held = ""; body = ""; file = FILENAME
  }
  {
    if (held == "") first = FNR
    if (match($0, /\\$/) && !match($0, /^[ \t]*#/)) { held = held substr($0, 1, length($0) - 1) " "; next }
    line = held $0
    held = ""
    whole(line, first)
  }
  END { if (held != "") whole(held, first) }
'
phone_patterns="$(awk -F'\t' '$1 == "phone-command" { print $2 }' "$data_file" 2>/dev/null || true)"
phone_scripts=()
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*.sh | tool/*.sh) ;; *) continue ;; esac
  case "$f" in *_test.sh | tool/ci/lint_actions.sh | tool/secrets/*) continue ;; esac
  phone_scripts+=("$f")
done
if [ -z "$phone_patterns" ]; then
  finding "$data_file" 1 "no phone-command line"
elif [ "${#phone_scripts[@]}" -gt 0 ]; then
  found="$(PHONE_PATTERNS="$phone_patterns" awk "$phone_calls" turn=1 "${phone_scripts[@]}" turn=2 "${phone_scripts[@]}")" ||
    finding "$data_file" 1 "the phone-command lines could not be read as patterns"
  while IFS=$'\t' read -r f ln what; do
    [ -n "$f" ] || continue
    finding "$f" "$ln" "$what"
  done <<< "$found"
fi
end_section "every call to a phone ends with its limit"

echo ""
if [ "$status" -eq 0 ]; then
  echo "Action rules passed."
else
  echo "Action rules FAILED." >&2
fi
exit "$status"  # passes: 1 when a rule found something
