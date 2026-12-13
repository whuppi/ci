#!/usr/bin/env bash
# Checks this repository's own rules for how an action is built. Twenty rules,
# each a section that prints a "clean" line or every finding as
# <file>:<line>: <what>; the exit status is 1 when any rule has a finding, so
# one run shows everything that is wrong. Paths and words that name a machine
# or a capability sit in this file's code only in rule 20's own word list; the
# other rules read their paths from tool/ci/lint_data.txt at run time, and
# rule 20 proves the point for every other file.
#
#   1. no logic in YAML   — a run: block of an action.yml, and of a workflow
#        of this repository (.github/workflows/*), has at most 8 lines
#        that are not blank or comments, no line that begins with if, for,
#        while, until, case or function, no function definition, and no
#        GitHub expression in its text (values pass through env:). Logic
#        lives in a script beside the action that has a test.
#   2. every script has a test — each *.sh under actions/ has <name>_test.sh
#        beside it, or its name is written in the header of a *_test.sh beside
#        it as `Tests: a.sh b.sh`.
#   3. every test is beside its script — each *_test.sh has <name>.sh beside
#        it, or `# Tests: <path of the script>` as its line 2, and ends with the
#        line `echo "<file name without .sh>: all cases pass"`. `make test-tools`
#        runs every *_test.sh it finds, so a test is never left out of a list.
#   4. every row key is decided for the machine — each key of the second part
#        of tool/row_keys.txt (the read keys) is in exactly one of the lists
#        the script named by the lint data file's row-check-script line holds,
#        each written as a `for key in <keys>; do` line.
#   5. every capability is proven or excused — each folder under
#        actions/capabilities/ is used by a job of .github/workflows/self-check.yml
#        (as ./actions/capabilities/<name> or ./ci/actions/capabilities/<name>,
#        or as a row key inside a row: value or in a generated row, a line
#        `- { name: ..., <name>: ..., }` of a matrix), or has a line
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
#        name or starts with a folder name and a hyphen (the folder name with
#        its own qualifier). A key with another default is a value key and is
#        not checked.
#   8. no two scripts share a name — a *.sh that is not a test has a name no
#        other script under actions/ or tool/ has.
#   9. every input and output is described — each input and output of an
#        action.yml has a description, and its id is lower case (letters,
#        digits, hyphens and underscores, starting with a letter).
#  10. a long script has its reason — a *.sh over 300 lines has a line
#        `<path><TAB><reason>` in tool/ci/long_scripts.txt; a line for a script
#        that is not over 300 lines, or with no reason, is a finding.
#  11. an override is the capability's — each variable a script under actions/
#        lists under `# Overrides for the offline test` starts with the
#        folder's name in upper case and an underscore.
#  12. a result goes through write_result — a script under actions/ names no
#        GITHUB_OUTPUT and writes no file by `>` or `>>` onto RESULT_FILE.
#  13. a doc names paths that exist — each `actions/...`, `tool/...`, `hooks/...`
#        or `.github/...` path in backticks in README.md, CONTRIBUTING.md and
#        docs/*.md exists, or has a line `<path><TAB><where it lives>` in
#        tool/ci/doc_paths_elsewhere.txt (a file of a consumer).
#  14. a script says what it does on line 2 — line 2 of a *.sh under actions/
#        and tool/ci/ is a comment sentence that does not begin with the file's
#        own name.
#  15. a job name has one form — each job `name:` of every
#        .github/workflows/self-*.yml is `${{ matrix.name }}` (a generated
#        row's own name), the `<kind>: <what>` form the support tool gives a
#        generated row with kind one of static, capability, action or run, or
#        one of the names a gate (branch
#        protection, a status-check reader) finds by name, listed in the rule.
#  16. no typed row in a generated matrix — in a workflow with a
#        `# support:begin matrix-<class>` block, an entry of a `strategy.matrix.include`
#        list outside the marker blocks that carries a `name:` key is a finding:
#        the list is generated, so the row belongs in tool/support.yaml.
#  17. the runner word is a runner label — a hand-written `capability:` or
#        `action:` job name that ends in `(<word>)` has <word> one of the
#        labels in the file named by the lint data file's runner-labels line,
#        or `${{ matrix.<key> }}` with every value of <key> in the job's own
#        include list one of those labels.
#  18. a job that is given a machine has work — in a workflow job of three or
#        more steps, when every step after the first two carries an `if` that
#        reads an output of one of the first two steps, the job decides
#        whether it runs after the runner already started; it must gate with
#        a job-level `if` or take its matrix from a job's output. Steps gated
#        on the resolved row (`steps.row.outputs.<key>`) run a capability per
#        row value and are not the fault.
#  19. max-parallel belongs to a one-at-a-time job — in a workflow job, a
#        `strategy.max-parallel` key is a finding unless the job holds a
#        `matrix-<class>-one-at-a-time` generated block, and such a job must
#        hold `max-parallel: 1`: the one-machine bound of a scarce runner is
#        the job's shape, set once, never a row's number.
#  20. generic code names no capability or system — no word naming a
#        capability folder (read from actions/capabilities/ at run time) or a
#        system (this rule's own word list) appears, whole and case-blind and
#        in comments too, in the support tool's lib and bin, in
#        tool/ci/capability_lib.sh, in tool/ci/retry_run.sh, or in this file
#        outside the word list line itself. Such a name belongs in a model, in
#        a data file a rule reads, or in the capability's own folder.
#
# Files are read from git (tracked and new files that are not ignored), so a
# script that is not added yet is linted too. Rules 1, 16 and 18 need yq and
# the lint refuses to run without it, since a run: block's extent and a row's
# keys are never read by pattern.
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

# ── 1. no logic in YAML ───────────────────────────────────────────────
begin "no logic in YAML (run: blocks of actions/**/action.yml and of every workflow)"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in
    actions/*/action.yml) steps='(.runs.steps // [])[]' ;;
    .github/workflows/*.yml | .github/workflows/*.yaml) steps='(.jobs // {})[] | (.steps // [])[]' ;;
    *) continue ;;
  esac
  # One row per run: block, "<line of the run key> <the block, base64>".
  if ! rows=$(yq "$steps"' | select(has("run")) | ((.run | line) | tostring) + " " + (.run | @base64)' "$f" 2>&1); then
    finding "$f" 1 "does not parse: $rows"
    continue
  fi
  [ -n "$rows" ] || continue
  while IFS= read -r row; do
    line="${row%% *}"
    block=$(printf '%s' "${row#* }" | base64 --decode)
    count=$(printf '%s\n' "$block" | awk 'NF > 0 && $1 !~ /^#/ { n++ } END { print n + 0 }')
    if [ "$count" -gt 8 ]; then
      finding "$f" "$line" "run: block has $count lines of commands, at most 8 are allowed; move the logic into a script"
    fi
    if grep -E '^[[:space:]]*(if|for|while|until|case|function)[[:space:]]' >/dev/null <<<"$block"; then
      finding "$f" "$line" "run: block has control flow (if, for, while, until, case or function); move it into a script"
    fi
    if grep -E '\(\)[[:space:]]*\{' >/dev/null <<<"$block"; then
      finding "$f" "$line" "run: block defines a function; move it into a script"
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

# ── 3. every test is beside its script and closes ────────────────────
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

# ── 4. every row key is decided for the machine ───────────────────────
begin "every read key of tool/row_keys.txt is decided in the row check script"
keys_file=tool/row_keys.txt
data_file=tool/ci/lint_data.txt
data_value() {  # name: the value of a line of the data file
  [ -f "$data_file" ] || return 0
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
      { if (comment) { part++; comment = 0 } if (part == 2) print NR "\t" $1 }
    ' "$keys_file")
  fi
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
    grep -E "row:.*\"$cap\"[[:space:]]*:" >/dev/null <<<"$used" ||
    grep -E "^[[:space:]]*- \{ name: .*[ ,]$cap: " >/dev/null <<<"$used"; then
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

# ── 8. no two scripts share a name ───────────────────────────────────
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

# ── 9. every input and output is described ────────────────────────────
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

# ── 10. a long script has its reason ──────────────────────────────────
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

# ── 11. an override is the capability's ───────────────────────────────
begin "every override a script lists starts with its folder's name"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/*.sh) ;; *) continue ;; esac
  case "$f" in *_test.sh) continue ;; esac
  folder="${f%/*}"
  folder="${folder##*/}"
  prefix="$(printf '%s' "$folder" | tr 'a-z-' 'A-Z_')_"
  vars=$(awk '/^# Overrides? for the offline test/ { on = 1; next } on && !/^#/ { on = 0 } on && /^#   [A-Z][A-Z0-9_]+( |$)/ { print NR "\t" $2 }' "$f")
  while IFS=$'\t' read -r line var; do
    [ -n "$var" ] || continue
    case "$var" in "$prefix"*) ;; *) finding "$f" "$line" "override $var does not start with $prefix" ;; esac
  done <<<"$vars"
done
end_section "every override starts with its folder's name"

# ── 12. a result goes through write_result ────────────────────────────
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

# ── 13. a doc names paths that exist ──────────────────────────────────
begin "every path a doc names in backticks exists"
elsewhere=tool/ci/doc_paths_elsewhere.txt
away=""
if [ -f "$elsewhere" ]; then
  while IFS= read -r l || [ -n "$l" ]; do
    case "$l" in "" | "#"*) continue ;; esac
    away="$away ${l%%$'\t'*}"
  done <"$elsewhere"
fi
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in README.md | CONTRIBUTING.md | docs/*.md) ;; *) continue ;; esac
  hits=$(grep -noE '`(actions|tool|hooks|\.github)/[A-Za-z0-9_./-]+`' "$f" || true)
  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    line="${hit%%:*}"
    path="${hit#*:}"
    path="${path//\`/}"
    path="${path%/}"
    case " $away " in *" $path "*) continue ;; esac
    found=0
    for g in ${all_files[@]+"${all_files[@]}"}; do
      case "$g" in "$path" | "$path"/*) found=1; break ;; esac
    done
    [ "$found" -eq 1 ] || finding "$f" "$line" "names $path, which does not exist; a path of a consumer goes in $elsewhere"
  done <<<"$hits"
done
end_section "every path a doc names exists"

# ── 14. a script says what it does on line 2 ──────────────────────────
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

# ── 15. a job of a self workflow has a name in one form ───────────────
begin "every job name of the self-*.yml workflows has one form"
# Names a gate (branch protection, a status-check reader) finds by name are
# allowed as they are, one per word list below. None exists in this repository
# today; a name a gate starts to read by name is added here.
gate_named=""
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in .github/workflows/self-*.yml) ;; *) continue ;; esac
  n=0
  while IFS= read -r jline || [ -n "$jline" ]; do
    n=$((n + 1))
    case "$jline" in "    name: "*) ;; *) continue ;; esac
    jname="${jline#    name: }"
    jname="${jname#\"}"
    jname="${jname%\"}"
    case " $gate_named " in *" $jname "*) continue ;; esac
    case "$jname" in
      '${{ matrix.name }}') ;;
      "static: "?* | "capability: "?* | "action: "?* | "run: "?*) ;;
      *) finding "$f" "$n" "the job name '$jname' is not <kind>: <what>, with kind one of static, capability, action, run" ;;
    esac
  done <"$f"
done
end_section "every job name has one form"

# ── 16. no hand-written row in a generated matrix ─────────────────────
begin "no typed row outside the markers of a generated matrix"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in .github/workflows/*.yml | .github/workflows/*.yaml) ;; *) continue ;; esac
  grep -Fq '# support:begin matrix' "$f" || continue
  # Blank the marker blocks line for line, so every other line keeps its number
  # and the finding's line is the file's own.
  tmp="$(mktemp)" || { finding "$f" 1 "cannot make a temp file to read the markers"; continue; }
  awk '
    /^[[:space:]]*# support:end/ { inblock = 0; print ""; next }
    /^[[:space:]]*# support:begin/ { inblock = 1; print ""; next }
    inblock { print ""; next }
    { print }
  ' "$f" > "$tmp"
  rows=$(yq '(.jobs // {})[] | (.strategy.matrix.include // [])[] | select(has("name")) | ((. | line) | tostring)' "$tmp" 2>/dev/null) || rows=""
  for rline in $rows; do
    finding "$f" "$rline" "a row of this list is generated; add it to tool/support.yaml"
  done
  rm -f "$tmp"
done
end_section "no row typed outside the markers"

# ── 17. the runner word of a job name is a runner label ───────────────
begin "every hand-written capability and action job names its runner with a runner label"
runner_labels=""
labels_file="$(data_value runner-labels)"
if [ -z "$labels_file" ]; then
  finding "$data_file" 1 "no runner-labels line"
elif [ ! -f "$labels_file" ]; then
  finding "$labels_file" 1 "missing"
else
  runner_labels="$(awk -F'\t' '$0 !~ /^#/ && NF >= 2 { printf "%s ", $2 }' "$labels_file" | sed 's/[[:space:]]*$//')"
  [ -n "$runner_labels" ] || finding "$labels_file" 1 "names no label"
fi
if [ -n "$runner_labels" ]; then
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in .github/workflows/*.yml | .github/workflows/*.yaml) ;; *) continue ;; esac
  n=0
  while IFS= read -r jline || [ -n "$jline" ]; do
    n=$((n + 1))
    case "$jline" in "    name: "*) ;; *) continue ;; esac
    jname="${jline#    name: }"
    jname="${jname#\"}"
    jname="${jname%\"}"
    case "$jname" in "capability: "?* | "action: "?*) ;; *) continue ;; esac
    case "$jname" in
      *"("*) word="${jname##*\(}" ;;
      *) continue ;;
    esac
    case "$word" in
      *")") word="${word%)}" ;;
      *) continue ;;
    esac
    case "$word" in
      '${{ matrix.'*' }}')
        key="${word#\$\{\{ matrix.}"
        key="${key% \}\}}"
        rows=$(awk -v ln="$n" -v key="$key" '
          NR <= ln { next }
          /^  [A-Za-z0-9_.-]+:/ { exit }
          /^          - / {
            v = ""
            if (index($0, key ": ") > 0) {
              v = $0
              sub(".*" key ": ", "", v)
              sub("[,}].*", "", v)
              gsub(/"/, "", v)
              sub(/[[:space:]]+$/, "", v)
            }
            print NR "\t" v
          }
        ' "$f")
        if [ -z "$rows" ]; then
          finding "$f" "$n" "the name ends in a matrix value but the job's include list has no row"
          continue
        fi
        while IFS=$'\t' read -r rline rval; do
          [ -n "$rline" ] || continue
          if [ -z "$rval" ]; then
            finding "$f" "$rline" "the row gives no value for $key"
            continue
          fi
          hit=0
          for lab in $runner_labels; do
            [ "$rval" = "$lab" ] && hit=1
          done
          [ "$hit" -eq 1 ] || finding "$f" "$rline" "the row's $key value '$rval' is not a runner label ($runner_labels)"
        done <<<"$rows"
        ;;
      *)
        hit=0
        for lab in $runner_labels; do
          [ "$word" = "$lab" ] && hit=1
        done
        [ "$hit" -eq 1 ] || finding "$f" "$n" "the runner word '$word' of the job name is not a runner label ($runner_labels)"
        ;;
    esac
  done <"$f"
done
fi
end_section "every runner word is a runner label"

# ── 18. a job that is given a machine has work ─────────────────────
begin "no job decides after the first two steps whether it runs"
# One line per step: job, index, id, if, line.
# The row resolver's outputs drive which capability each step runs: work,
# not a decision whether the job runs; that step's id is never a gate.
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in .github/workflows/*.yml | .github/workflows/*.yaml) ;; *) continue ;; esac
  rows=$(yq '(.jobs // {}) | to_entries[] | . as $j
    | ($j.value.steps // []) | to_entries[]
    | $j.key + "\t" + ((.key + 1) | tostring) + "\t" + (.value.id // "-") + "\t"
      + (((.value.if // "-") | sub("\n"; " ")) | sub("\t"; " ")) + "\t"
      + ((.value | line) | tostring)' "$f" 2>/dev/null) || continue
  [ -n "$rows" ] || continue
  jobname=""; ids=(); conds=(); slines=()
  flush_job() {
    local n=${#ids[@]} i ref
    [ "$n" -ge 3 ] || return 0
    local gates="" g
    for g in "${ids[0]}" "${ids[1]}"; do
      case "$g" in "-" | row | *[!a-zA-Z0-9_-]*) continue ;; esac
      gates="$gates $g"
    done
    [ -n "${gates// /}" ] || return 0
    local clean=1 gated=0 first_line="" gate_ref=""
    i=2
    while [ "$i" -lt "$n" ]; do
      ref=""
      for g in $gates; do
        case "${conds[i]}" in *"steps.$g.outputs."*) ref="$g"; break ;; esac
      done
      if [ -z "$ref" ]; then clean=0; break; fi
      gated=$((gated + 1))
      if [ -z "$first_line" ]; then first_line="${slines[i]}"; gate_ref="$ref"; fi
      i=$((i + 1))
    done
    [ "$clean" = 1 ] && [ "$gated" -gt 0 ] || return 0
    finding "$f" "$first_line" "$jobname: every step after the first two is gated on steps.$gate_ref.outputs — a job decides whether it runs before it is given a machine: gate it with a job-level if or give it a matrix from a job's output"
  }
  while IFS=$'\t' read -r j _ sid sif sline; do
    [ -n "$j" ] || continue
    if [ "$j" != "$jobname" ]; then
      flush_job
      jobname="$j"; ids=(); conds=(); slines=()
    fi
    ids+=("$sid"); conds+=("$sif"); slines+=("$sline")
  done <<<"$rows"
  flush_job
done
end_section "no job gates its whole work on its own early step"

# ── 19. max-parallel belongs to a one-at-a-time job ──────────────────
begin "max-parallel appears only on a job holding a one-at-a-time block, and holds 1 there"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in .github/workflows/*.yml | .github/workflows/*.yaml) ;; *) continue ;; esac
  hits="$(awk '
    function report() {
      if (mpl && !oa)
        print mlline "\t" "max-parallel on a job that holds no one-at-a-time matrix block; the one-machine bound belongs to a scarce runner only"
      else if (oa && !mpl)
        print oaline "\t" job ": a one-at-a-time block with no max-parallel: 1; the job may take more than one machine at once"
      else if (oa && mv != "1")
        print mlline "\t" job ": a one-at-a-time job holds max-parallel: 1, found " mv
    }
    /^  [A-Za-z0-9_.-]+:/ {
      if (job != "") report()
      job = $0; sub(/^  /, "", job); sub(/:.*$/, "", job)
      oa = 0; oaline = 0; mpl = 0; mlline = 0; mv = ""
      next
    }
    job != "" && /support:begin matrix-[A-Za-z0-9_-]*one-at-a-time/ {
      if (!oa) { oa = 1; oaline = NR }
    }
    job != "" && /^      max-parallel:/ {
      mpl = 1; mlline = NR; mv = $0
      sub(/^      max-parallel:[[:space:]]*/, "", mv)
      sub(/[[:space:]]*$/, "", mv)
    }
    END { if (job != "") report() }
  ' "$f")"
  while IFS=$'\t' read -r hline hwhat; do
    [ -n "$hline" ] || continue
    finding "$f" "$hline" "$hwhat"
  done <<<"$hits"
done
end_section "max-parallel only on one-at-a-time jobs, always at 1"

# ── 20. generic code names no capability or system ──────────────────
begin "generic code names no capability and no system"
agnostic_words="ios iphone macos android windows linux ubuntu simctl xcode xcrun"
cap_words=""
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in actions/capabilities/*/action.yml) rest="${f#actions/capabilities/}"; cap_words="$cap_words ${rest%%/*}" ;; esac
done
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in
    tool/support_matrix/lib/* | tool/support_matrix/bin/* | tool/ci/capability_lib.sh | tool/ci/lint_actions.sh | tool/ci/retry_run.sh) ;;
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

echo ""
if [ "$status" -eq 0 ]; then
  echo "Action rules passed."
else
  echo "Action rules FAILED." >&2
fi
exit "$status"
