#!/usr/bin/env bash
# The architecture lint of the actions. Seven rules, each a section that prints a
# "clean" line or every finding as <file>:<line>: <what>; the exit status is 1
# when any rule has a finding, so one run shows everything that is wrong.
#
#   1. no logic in YAML   — a run: block of an action.yml has at most 8 lines
#        that are not blank or comments, no line that begins with if, for,
#        while, until, case or function, no function definition, and no
#        GitHub expression in its text (values pass through env:). Logic
#        lives in a script beside the action that has a test.
#   2. every script has a test — each *.sh under actions/ has <name>_test.sh
#        beside it, or its name is written in the header of a *_test.sh beside
#        it as `Tests: a.sh b.sh`.
#   3. every test runs   — each *_test.sh of the repository is named in the
#        test-tools target of the Makefile, and each one named there exists.
#   4. every row key is decided for the machine — each key of the second part
#        of tool/row_keys.txt (the read keys) is in exactly one of the lists
#        that actions/capabilities/linux-vm/check_row_for_vm.sh holds, each written as
#        a `for key in <keys>; do` line.
#   5. every capability is proven or excused — each folder under
#        actions/capabilities/ is used by a job of .github/workflows/self-check.yml
#        (as ./actions/capabilities/<name> or ./ci/actions/capabilities/<name>,
#        or as a row key inside a row: value), or has a line
#        `<name><TAB><reason>` in tool/ci/unproven_capabilities.txt. A line for
#        a capability that a job proves, and a line with no reason, are findings.
#
#   6. every action folder has an action.yml — each folder directly under
#        actions/ (except capabilities) and under actions/capabilities/ holds
#        an action.yml; a folder of scripts alone is a place that belongs
#        beside the action that uses it, or in tool/ci/.
#   7. a switch key is its capability's folder name — in actions/setup and
#        actions/run, the first steps.row.outputs.<key> that the `if:` of a step
#        reads, when the step uses actions/capabilities/<folder>, is <folder>;
#        and a key of tool/row_keys.txt with the default false is a folder
#        name or starts with a folder name and a hyphen (rust-ghcr-target).
#        A key with another default is a value key and is not checked.
#
# Files are read from git (tracked and new files that are not ignored), so a
# script that is not added yet is linted too. Rule 1 needs yq and refuses to run
# without it, since a run: block's extent is never read by pattern.
#
# Usage: lint_architecture.sh [root]    (default: the git top level)
set -uo pipefail

if [ "$#" -gt 1 ]; then
  echo "usage: lint_architecture.sh [root]" >&2
  exit 2
fi
if [ "$#" -eq 1 ]; then
  root="$1"
else
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "lint_architecture: run inside a git repo or give a root" >&2; exit 2; }
fi
cd "$root" || { echo "lint_architecture: cannot enter $root" >&2; exit 2; }

if ! command -v yq >/dev/null 2>&1; then
  echo "lint_architecture: yq is required to read the run: blocks (brew install yq / snap install yq)" >&2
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

# ── 1. no logic in YAML ───────────────────────────────────────────────
begin "no logic in YAML (run: blocks of actions/**/action.yml)"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*/action.yml) ;; *) continue ;; esac
  # One row per run: block, "<line of the run key> <the block, base64>".
  if ! rows=$(yq '(.runs.steps // [])[] | select(has("run")) | ((.run | line) | tostring) + " " + (.run | @base64)' "$f" 2>&1); then
    finding "$f" 1 "does not parse: $rows"
    continue
  fi
  [ -n "$rows" ] || continue
  while IFS= read -r row; do
    line="${row%% *}"
    block=$(printf '%s' "${row#* }" | base64 --decode)
    count=$(printf '%s\n' "$block" | awk 'NF > 0 && $1 !~ /^#/ { n++ } END { print n + 0 }')
    if [ "$count" -gt 8 ]; then
      finding "$f" "$line" "run: block has $count lines of commands, at most 8 are allowed; move the logic into a script beside the action"
    fi
    if grep -E '^[[:space:]]*(if|for|while|until|case|function)[[:space:]]' >/dev/null <<<"$block"; then
      finding "$f" "$line" "run: block has control flow (if, for, while, until, case or function); move it into a script beside the action"
    fi
    if grep -E '\(\)[[:space:]]*\{' >/dev/null <<<"$block"; then
      finding "$f" "$line" "run: block defines a function; move it into a script beside the action"
    fi
    if grep -F '${{' >/dev/null <<<"$block"; then
      finding "$f" "$line" "run: block has a GitHub expression in its text; pass the value through env:"
    fi
  done <<<"$rows"
done
end_section "every run: block is a short call"

# ── 2. every script has a test ────────────────────────────────────────
begin "every script under actions/ has a test"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*.sh) ;; *) continue ;; esac
  case "$f" in *_test.sh) continue ;; esac
  name="${f##*/}"
  dir="${f%/*}"
  [ -f "$dir/${name%.sh}_test.sh" ] && continue
  covered=0
  for t in "$dir"/*_test.sh; do
    [ -f "$t" ] || continue
    listed=$(sed -n -E 's/^#[[:space:]]*Tests:[[:space:]]*(.*)$/\1/p' "$t")
    case " $listed " in *" $name "*) covered=1 ;; esac
  done
  if [ "$covered" -eq 0 ]; then
    finding "$f" 1 "no ${name%.sh}_test.sh beside it, and no *_test.sh beside it lists it as 'Tests: $name'"
  fi
done
end_section "every script has a test beside it"

# ── 3. every test runs ────────────────────────────────────────────────
begin "every *_test.sh is in the test-tools target of the Makefile"
listed_tests=""
if [ ! -f Makefile ]; then
  finding Makefile 1 "no Makefile"
else
  # The target's body: from the test-tools line to the next line that does not
  # start with a tab (a blank line ends it too).
  target=$(awk '
    /^test-tools:/ { on = 1; found = 1; next }
    on && /^\t/ { print NR "\t" $0; next }
    on { on = 0 }
    END { if (!found) print "none" }
  ' Makefile)
  if [ "$target" = none ]; then
    finding Makefile 1 "no test-tools target"
  else
    while IFS= read -r tline; do
      [ -n "$tline" ] || continue
      lineno="${tline%%$'\t'*}"
      words=$(grep -oE '[A-Za-z0-9_./-]+_test\.sh' <<<"${tline#*$'\t'}" || true)
      for word in $words; do
        listed_tests="$listed_tests $word"
        [ -f "$word" ] || finding Makefile "$lineno" "test-tools names $word, which does not exist"
      done
    done <<<"$target"
  fi
  for f in ${all_files[@]+"${all_files[@]}"}; do
    case "$f" in *_test.sh) ;; *) continue ;; esac
    case " $listed_tests " in
      *" $f "*) ;;
      *) finding "$f" 1 "not run by the test-tools target of the Makefile" ;;
    esac
  done
fi
end_section "every test is run, and every test named exists"

# ── 4. every row key is decided for the machine ───────────────────────
begin "every read key of tool/row_keys.txt is decided in check_row_for_vm.sh"
keys_file=tool/row_keys.txt
check_file=actions/capabilities/linux-vm/check_row_for_vm.sh
if [ ! -f "$keys_file" ]; then
  finding "$keys_file" 1 "missing"
elif [ ! -f "$check_file" ]; then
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
    { if (comment) { part++; comment = 0 } if (part == 2) print NR "\t" $1 }
  ' "$keys_file")
fi
end_section "every read key is in exactly one list"

# ── 5. every capability is proven or excused ──────────────────────────
begin "every capability is proven by a job or excused with a reason"
workflow=.github/workflows/self-check.yml
excuses=tool/ci/unproven_capabilities.txt
used=""
if [ -f "$workflow" ]; then
  # Comment lines prove nothing.
  used=$(grep -vE '^[[:space:]]*#' "$workflow" || true)
fi
caps=()
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/capabilities/*/action.yml) ;; *) continue ;; esac
  rest="${f#actions/capabilities/}"
  caps+=("${rest%%/*}")
done
proven_list=""
for cap in ${caps[@]+"${caps[@]}"}; do
  if grep -E "(^|[^[:alnum:]_.-])\./(ci/)?actions/capabilities/$cap([^[:alnum:]_-]|$)" >/dev/null <<<"$used" ||
    grep -E "row:.*\"$cap\"[[:space:]]*:" >/dev/null <<<"$used"; then
    proven_list="$proven_list $cap"
  fi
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
      *" $name "*) finding "$excuses" "$n" "$name is proven by a job of $workflow; remove its line" ;;
    esac
  done <"$excuses"
fi
for cap in ${caps[@]+"${caps[@]}"}; do
  case " $proven_list " in *" $cap "*) continue ;; esac
  case " $excused_list " in *" $cap "*) continue ;; esac
  finding "actions/capabilities/$cap" 1 "no job of $workflow proves it and $excuses has no line for it"
done
end_section "every capability has a job or a reason"

# ── 6. every action folder has an action.yml ─────────────────────────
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

# ── 7. a switch key is its capability's folder name ───────────────────
begin "every switch key is the folder name of its capability"
folders=""
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/capabilities/*/action.yml) rest="${f#actions/capabilities/}"; folders="$folders ${rest%%/*}" ;; esac
done
for f in actions/setup/action.yml actions/run/action.yml; do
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
    is_folder=0
    for folder in $folders; do
      case "$key" in "$folder" | "$folder"-*) is_folder=1 ;; esac
    done
    [ "$is_folder" -eq 1 ] || finding tool/row_keys.txt "$n" "key $key has the default false but is not a capability folder name and does not start with one and a hyphen"
  done < tool/row_keys.txt
fi
end_section "every switch key is a folder name"

echo ""
if [ "$status" -eq 0 ]; then
  echo "Architecture lint passed."
else
  echo "Architecture lint FAILED." >&2
fi
exit "$status"
