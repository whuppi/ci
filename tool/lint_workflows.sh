#!/usr/bin/env bash
# Checks the workflows of a repository: the one form of a job's name, the four kinds of job, the shape of a plan or static job, a runner word that a generated row gives, the time of every job, the one gate of a workflow, its schedules, and which workflow an edit of a pull request starts. Each rule prints every finding as <file>:<line>: <what>; the exit status is 1 when any rule has a finding, so one run shows everything that is wrong.
#
#   1. no logic in YAML — a run: block of a composite action (any action.yml or
#        action.yaml that git lists) and of a workflow has no control flow (if,
#        for, while, until, case or function), no function definition and no
#        GitHub expression in its text. Values pass through env:, and logic
#        lives in a script with a test beside it.
#   2. a job name has one form — in a workflow without a gate job, a job with
#        steps is named <kind>: <what>, with a kind of lower-case letters,
#        digits and hyphens. Every workflow with a trigger other than
#        workflow_call alone is read; a job with a job-level uses: has no steps.
#   3. four kinds of job — in a workflow with a gate job, a job with steps is
#        plan:, static: or gate:, or a generated row between the
#        "# support:begin rows" and "# support:end rows" markers. A job that
#        takes a machine is a generated row, or a static or plan job. In every
#        workflow, a job named capability: <what> is refused.
#   4. a plan or static job has one shape — in a workflow with a gate job, a
#        plan: or static: job runs on the gate job's runner, which must be a
#        literal; it has no strategy and no step that uses actions/capabilities/
#        or actions/row. A job with a job-level uses: has no runs-on to check.
#   5. a runner word is a generated row's — a job name that ends in (<word>) has
#        <word> as the tail of a generated row's name; a (${{ matrix.<key> }})
#        tail takes each value of <key> in the generated rows. A parenthesised
#        tail in a repository with no generated row is a finding.
#   6. a job given a machine has work — in a job of three or more steps, when
#        every step after the first two is gated on an output of one of them,
#        the job decides after its runner has started; it gates with a job-level
#        if, or takes its matrix from a job's output.
#   7. every job with steps states its time — a job with steps has a
#        timeout-minutes; a job with a job-level uses: has none.
#   8. a workflow with a gate job has one gate — a workflow with a gate job or
#        with rows jobs has exactly one job named "gate: <the workflow's name>",
#        with if: always(), and that job needs every other job of the workflow.
#        In a workflow that runs on pull_request the name ends with the base
#        branch, as the expression of tool/ci/gate_name_lib.sh: GitHub's
#        required checks read the newest run of a workflow on a commit, so a
#        gate judged for one branch must not carry the name another requires.
#   9. a workflow that runs the row classes states its schedules — a workflow
#        that calls actions/plan has exactly two schedule crons: one
#        weekly (a weekday, no day of month) and one monthly (a day of month).
#  10. a workflow named by name exists — every name in a workflow_run's
#        workflows list, and every name in the workflows: input of a call of
#        unattended-failures.yml or absorbed-failures.yml (local or at a ref),
#        is the name: of a workflow file in .github/workflows/.
#  11. a caller grants what the called workflow asks for — a job that calls a
#        reusable workflow of whuppi/ci or of its own repository grants every
#        permission a job of that workflow asks for, at its level or above:
#        GitHub refuses the whole run at startup otherwise ("permissions can
#        only be maintained or reduced, not elevated", GitHub's "Reuse
#        workflows"). The grant is the job's permissions, else the workflow's;
#        a caller that states neither takes the repository's default, which no
#        file shows, and is not judged. A workflow of whuppi/ci is read from the
#        tree this script is in, which is the release the callers pin.
#  12. an edit starts the pull request workflow alone, and a label starts no
#        workflow with a gate — an edit of a pull
#        request's title or base branch changes what pull-request.yml reads and
#        nothing a row reads. So the workflow that calls pull-request.yml (of
#        whuppi/ci or of its own repository) has a gate, no rows, and the
#        pull_request types opened, synchronize, reopened and edited; no other
#        workflow with a gate takes edited, labeled or unlabeled, since the run of
#        one would stand in for the run of the push: GitHub's required checks read
#        the newest run of a commit alone; and a repository with a gate on
#        pull_request has exactly one workflow that calls pull-request.yml.
#  13. an upload to pub.dev is of a checked archive — a pub publish in a run:
#        block names the file it uploads (--from-archive), or packs one
#        (--to-archive), or is a dry run: any other packs the tree at the moment of
#        the upload, which nothing has looked at. A repository that calls the
#        shared release.yml has the make target archive, which that workflow runs.
#        Where the check stands is the package's own order: an archive that holds
#        what its release uploads cannot be made before the tag.
#  14. a row written by hand has the time of a generated one — a job that hands
#        actions/row or actions/row-run a row as text outlives the row's
#        timeout_minutes by the minutes the support tool adds (reportMinutes), or
#        GitHub ends the job first and a hung target leaves no log.
#  15. nothing writes the Actions cache — every action of another owner that a
#        workflow or an action.yml of the repository uses has a line in
#        tool/outside_actions.txt of whuppi/ci, and meets it: refused, never with
#        an input that switches its cache on, or only with the input that
#        switches it off. An action with no line is a finding, so a new one is
#        read before it is used.
#  16. an environment a job names is stated — every environment: of a job, and
#        every branch a call of release.yml passes, is an entry under
#        environments: of .github/reviews.yml (tool/ci/environments_lib.sh says
#        what an entry holds, and a fault in the file is a finding). An expression
#        of inputs.branch or github.ref_name takes the names of on.push.branches
#        and of the branch input's options; github.ref_name in a workflow that
#        only a person starts is any stated environment, and needs one; a workflow_call workflow is judged at
#        its caller.
#  17. a release or a deploy runs in a stated environment — whatever its file is
#        called, a job that publishes or deploys (release.sh or the release tool
#        in a mode that writes, gh release create, upload, edit or delete, pub
#        publish that is no dry run, deploy.sh, a docker push, make deploy,
#        release or publish) names a stated environment, or needs a job that does.
#  18. whuppi has one switch — in a repository of whuppi, a step that uses
#        whuppi/ci's plan, row or row-setup action passes no `virtual-macs` (the
#        model's virtual_macs is the switch). A repository is whuppi's when
#        GITHUB_REPOSITORY_OWNER says so, else when its origin is
#        github.com/whuppi/.
#  21. a call gives an action what it declares — no input an action does not
#        declare, and every required one, of whuppi/ci's actions at the pinned
#        release and of the repository's own.
#  20. the strangers' road holds nothing — a workflow on pull_request_target with
#        rows checks nothing out and brings no tree onto the runner, reads no
#        secret but the image key and GITHUB_TOKEN, grants no write, uses only
#        whuppi/ci's and pinned actions, names an environment with reviewers on
#        every rows job, and gives every row the pull request's head.
#  22. a job with the rows of a check runs on no draft — in a pull_request
#        workflow, a job whose matrix holds a rows-of block has the condition
#        github.event.pull_request.draft != true, outside every `||`, and the
#        workflow's types name ready_for_review.
#  19. a Mac job is a row the model writes — no label of the claimed system of
#        the tool's data/places.json is a runs-on, a matrix runner or a choice or
#        default of a runner input outside a support:begin block, in an
#        expression neither, but as the index into a plan's runners.
#
# Files are read from git (tracked and new files that are not ignored), so a
# file that is not added yet is linted too. The script needs yq and refuses to
# run without it, since a run: block's extent and a row's keys are never read
# by pattern. It reads no file of whuppi/ci but the called workflows, the
# gate's name and the outside actions of its own tree, so it runs at any repository's root.
#
# Usage: lint_workflows.sh [root]    (default: the git top level)
set -uo pipefail

# The tree this script is in, found before the working directory changes.
tool_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$tool_root/tool/ci/gate_name_lib.sh"
source "$tool_root/tool/ci/environments_lib.sh"

if [ "$#" -gt 1 ]; then
  echo "usage: lint_workflows.sh [root]" >&2
  exit 2
fi
if [ "$#" -eq 1 ]; then
  root="$1"
else
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "lint_workflows: run inside a git repo or give a root" >&2; exit 2; }
fi
cd "$root" || { echo "lint_workflows: cannot enter $root" >&2; exit 2; }

if ! command -v yq >/dev/null 2>&1; then
  echo "lint_workflows: yq is required to read the workflows (brew install yq / snap install yq)" >&2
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

# line_of <file> <from> <text>: the first line at or after <from> that holds
# <text> as written, or <from> when no line does. yq's line is short by the
# comment and blank lines before a key (a file's header), so a finding takes
# its line from the text it reports, searched from yq's line on.
line_of() {
  awk -v from="$2" -v text="$3" '
    NR >= from && text != "" && index($0, text) > 0 { print NR; found = 1; exit }
    END { if (!found) print from }
  ' "$1"
}

# key_line <file> <key>: the line of a job's key under jobs:, where yq does not
# give a line for a key, so the search starts at the top of the file.
key_line() {
  awk -v k="  $2:" 'index($0, k) == 1 { print NR; exit }' "$1"
}

# rows_lines <file>: the number of every line between the rows markers, one per line.
rows_lines() {
  awk '
    /^[[:space:]]*# support:end (strangers-)?rows[[:space:]]*$/ { inblock = 0; next }
    /^[[:space:]]*# support:begin (strangers-)?rows[[:space:]]*$/ { inblock = 1; next }
    inblock { print NR }
  ' "$1"
}

# generated <file> <line>: status 0 when the line stands between a support:begin
# marker and its end, so the support tool wrote it.
generated() {
  awk -v n="$2" '
    /^[[:space:]]*# support:end / { inblock = 0 }
    /^[[:space:]]*# support:begin / { inblock = 1 }
    NR == n { exit !inblock }
  ' "$1"
}

# gate_keys <file>: the key of every job named gate: <what>, one per line.
gate_keys() {
  yq -r '(.jobs // {}) | to_entries[] | select((.value.name // "") | test("^gate: ")) | .key' "$1" 2>/dev/null
}

# pull_request_types <file>: the types of the file's pull_request and
# pull_request_target triggers, one per line (GitHub's three when one states
# none). Status 1 when the workflow runs on neither.
pull_request_types() {
  local types
  types="$(yq -o=json '.on' "$1" 2>/dev/null | jq -r '
    (if type == "object" then . elif type == "array" then (map({(.): null}) | add // {}) else {(.): null} end) as $on
    | [$on | to_entries[] | select(.key == "pull_request" or .key == "pull_request_target")
        | (.value.types? // ["opened", "synchronize", "reopened"])[]] | unique[]')" || return 1
  [ -n "$types" ] || return 1
  printf '%s\n' "$types"
}

# calls_pull_request <file>: status 0 when a job of the file calls the reusable
# pull-request.yml, of whuppi/ci or of its own repository.
calls_pull_request() {
  grep -E '^(\./|whuppi/ci/)\.github/workflows/pull-request\.yml(@|$)' \
    <<<"$(yq -r '(.jobs // {}) | .[] | .uses // ""' "$1" 2>/dev/null)" >/dev/null
}

wf_files=()
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in
    .github/workflows/*.yml | .github/workflows/*.yaml) wf_files+=("$f") ;;
  esac
done

# ── 1. no logic in YAML ───────────────────────────────────────────────
begin "no logic in YAML (run: blocks of every composite action and workflow)"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in
    action.yml | action.yaml | */action.yml | */action.yaml) steps='(.runs.steps // [])[]' ;;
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
    if grep -E '^[[:space:]]*(if|for|while|until|case|function)[[:space:]]' >/dev/null <<<"$block"; then
      text="$(grep -E '^[[:space:]]*(if|for|while|until|case|function)[[:space:]]' <<<"$block")"
      text="${text%%$'\n'*}"
      text="${text#"${text%%[! ]*}"}"
      finding "$f" "$(line_of "$f" "$line" "$text")" "run: block has control flow (if, for, while, until, case or function); move it into a script"
    fi
    if grep -E '\(\)[[:space:]]*\{' >/dev/null <<<"$block"; then
      text="$(grep -E '\(\)[[:space:]]*\{' <<<"$block")"
      text="${text%%$'\n'*}"
      text="${text#"${text%%[! ]*}"}"
      finding "$f" "$(line_of "$f" "$line" "$text")" "run: block defines a function; move it into a script"
    fi
    if grep -F '${{' >/dev/null <<<"$block"; then
      text="$(grep -F '${{' <<<"$block")"
      text="${text%%$'\n'*}"
      text="${text#"${text%%[! ]*}"}"
      finding "$f" "$(line_of "$f" "$line" "$text")" "run: block has a GitHub expression in its text; pass the value through env:"
    fi
  done <<<"$rows"
done
end_section "every run: block is free of control flow, functions and expressions"

# ── 2. a job name has one form ────────────────────────────────────────
begin "every job with steps in a workflow without a gate job has one name form (workflows with a trigger other than workflow_call)"
kind_re='^[a-z0-9]+(-[a-z0-9]+)*: .+$'
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  on_tag=$(yq -r '.on | tag' "$f" 2>/dev/null) || on_tag=""
  case "$on_tag" in
    '!!map') triggers=$(yq -r '.on | keys | .[]' "$f" 2>/dev/null) || triggers="" ;;
    '!!seq') triggers=$(yq -r '.on | .[]' "$f" 2>/dev/null) || triggers="" ;;
    '!!str') triggers=$(yq -r '.on' "$f" 2>/dev/null) || triggers="" ;;
    *) triggers="" ;;
  esac
  own=0
  while IFS= read -r t; do
    [ -n "$t" ] && [ "$t" != workflow_call ] && own=1
  done <<<"$triggers"
  [ "$own" -eq 1 ] || continue
  [ -z "$(gate_keys "$f")" ] || continue
  rows=$(yq '(.jobs // {}) | to_entries[] | select(.value.steps) | (((.value.name // .value) | line) | tostring) + "\t" + .key + "\t" + (.value.name // "")' "$f" 2>/dev/null) || rows=""
  while IFS=$'\t' read -r line key jname; do
    [ -n "$key" ] || continue
    if [ -z "$jname" ]; then
      finding "$f" "$(key_line "$f" "$key")" "job $key has steps and no name; name it as <kind>: <what>"
    elif ! [[ "$jname" =~ $kind_re ]]; then
      finding "$f" "$(line_of "$f" "$line" "$jname")" "job $key is named '$jname'; name it as <kind>: <what>, with a lower-case kind"
    fi
  done <<<"$rows"
done
end_section "every job with steps in a workflow without a gate job has one name form"

# ── 3. four kinds of job ──────────────────────────────────────────────
begin "every job with steps in a workflow with a gate job is plan:, static: or gate:, or a generated row between the rows markers"
kind_re='^(plan|static|gate): .+$'
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  [ -n "$(gate_keys "$f")" ] || continue
  rows_list="$(rows_lines "$f")"
  while IFS=$'\t' read -r key jname; do
    [ -n "$key" ] || continue
    [[ "$jname" =~ $kind_re ]] && continue
    line="$(key_line "$f" "$key")"
    grep -Fxq -- "$line" <<<"$rows_list" && continue
    finding "$f" "$line" "job $key takes a machine but is no plan:, static: or gate: job and no generated row; a job that takes a machine is a generated row, or a static or plan job"
  done < <(yq -r '(.jobs // {}) | to_entries[] | select(.value.steps) | .key + "\t" + (.value.name // "-")' "$f" 2>/dev/null)
done
end_section "every job with steps is one of the four kinds"

# ── 3b. no capability job ─────────────────────────────────────────────
begin "no job of any workflow is named capability: <what>; a check that takes a machine is a row of the support model"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  while IFS=$'\t' read -r key jname; do
    [ -n "$key" ] || continue
    case "$jname" in capability:*) ;; *) continue ;; esac
    # A row of a check of the group capability, written out by the support tool.
    ! generated "$f" "$(key_line "$f" "$key")" || continue
    finding "$f" "$(key_line "$f" "$key")" "job $key is named '$jname'; a capability job is refused: make the check a row of the support model in tool/support.yaml"
  done < <(yq -r '(.jobs // {}) | to_entries[] | .key + "\t" + (.value.name // "-")' "$f" 2>/dev/null)
done
end_section "no job is named capability"

# ── 4. a plan or static job has one shape ─────────────────────────────
begin "a plan or static job of a workflow with a gate job runs on the gate's runner, with no strategy and no capability or row step"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  gkey="$(gate_keys "$f" | sed -n 1p)"
  [ -n "$gkey" ] || continue
  gruns="$(yq -r ".jobs[\"$gkey\"][\"runs-on\"] // \"\"" "$f" 2>/dev/null)"
  if [ -z "$gruns" ] || [[ "$gruns" == *'${{'* ]]; then
    finding "$f" "$(key_line "$f" "$gkey")" "gate job $gkey has no literal runs-on; the plan and static jobs take the gate's runner, so it must be a literal"
    continue
  fi
  rows=$(yq -r '(.jobs // {}) | to_entries[] | select((.value.name // "") | test("^(plan|static): ")) | .key + "\t" + (.value["runs-on"] // "-") + "\t" + (.value | has("strategy") | tostring) + "\tuses:" + ([.value.steps[]?.uses // ""] | join(" "))' "$f" 2>/dev/null) || rows=""
  while IFS=$'\t' read -r key runs strat uses; do
    [ -n "$key" ] || continue
    uses="${uses#uses:}"
    line="$(key_line "$f" "$key")"
    # A job with a job-level uses: calls a reusable workflow, local or in another
    # repository. It has no runs-on of its own, so there is nothing to check here:
    # the called jobs carry their runners, and the call is the job.
    if [ "$runs" = - ]; then
      called="$(yq -r ".jobs[\"$key\"].uses // \"\"" "$f" 2>/dev/null)" || called=""
      if [ -n "$called" ]; then
        continue
      fi
    fi
    if [ "$runs" != "$gruns" ]; then
      finding "$f" "$line" "job $key runs on '$runs'; a plan or static job runs on the gate's runner, '$gruns'"
    fi
    if [ "$strat" = true ]; then
      finding "$f" "$line" "job $key has a strategy; a plan or static job takes one machine, never a matrix"
    fi
    if [[ "$uses" =~ actions/(capabilities/|row) ]]; then
      finding "$f" "$line" "job $key uses a capability or the row action; a plan or static job runs no capability and no row"
    fi
  done <<<"$rows"
done
end_section "every plan or static job has one shape"

# The tails of the generated rows: the (<word>) at the end of each name inside
# a marker block, one per line.
gen_tails=""
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  tails=$(awk '
    /^[[:space:]]*# support:begin/ { inblock = 1; next }
    /^[[:space:]]*# support:end/ { inblock = 0; next }
    inblock && index($0, "name: ") > 0 {
      v = $0
      sub(/.*name: /, "", v)
      if (v ~ /^"/) { sub(/^"/, "", v); sub(/".*$/, "", v) } else { sub(/[,}].*$/, "", v) }
      if (match(v, /\([^()]*\)$/)) print substr(v, RSTART + 1, RLENGTH - 2)
    }
  ' "$f")
  [ -n "$tails" ] && gen_tails="$gen_tails"$'\n'"$tails"
done

# The values of a matrix key in the generated rows of one file, one per line.
generated_values() {  # file key
  awk -v key="$2" '
    /^[[:space:]]*# support:begin/ { inblock = 1; next }
    /^[[:space:]]*# support:end/ { inblock = 0; next }
    inblock && index($0, key ": ") > 0 {
      v = $0
      sub(".*" key ": ", "", v)
      sub(/[,}].*$/, "", v)
      gsub(/"/, "", v)
      sub(/[[:space:]]+$/, "", v)
      print v
    }
  ' "$1"
}

# ── 5. a runner word is a generated row's ─────────────────────────────
begin "every job name that ends in (<word>) takes the word from a generated row"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  rows=$(yq '(.jobs // {}) | to_entries[] | select(.value.name) | ((.value.name | line) | tostring) + "\t" + .value.name' "$f" 2>/dev/null) || rows=""
  while IFS=$'\t' read -r line jname; do
    [ -n "$jname" ] || continue
    case "$jname" in *")") ;; *) continue ;; esac
    case "$jname" in *"("*) ;; *) continue ;; esac
    word="${jname##*\(}"
    word="${word%)}"
    case "$word" in
      '${{ matrix.'*' }}')
        key="${word#\$\{\{ matrix.}"
        key="${key% \}\}}"
        vals=$(generated_values "$f" "$key")
        if [ -z "$vals" ]; then
          finding "$f" "$(line_of "$f" "$line" "$jname")" "the job name ends in a matrix value of $key, and no generated row gives $key"
          continue
        fi
        while IFS= read -r v; do
          [ -n "$v" ] || continue
          grep -Fxq -- "$v" <<<"$gen_tails" || finding "$f" "$(line_of "$f" "$line" "$jname")" "the row's $key value '$v' is the tail of no generated row name"
        done <<<"$vals"
        ;;
      *)
        if [ -z "$word" ]; then
          finding "$f" "$(line_of "$f" "$line" "$jname")" "the job name ends in empty parentheses"
        elif ! grep -Fxq -- "$word" <<<"$gen_tails"; then
          finding "$f" "$(line_of "$f" "$line" "$jname")" "the runner word '$word' is the tail of no generated row name"
        fi
        ;;
    esac
  done <<<"$rows"
done
end_section "every runner word is a generated row's"

# ── 6. a job that is given a machine has work ─────────────────────────
begin "no job decides after the first two steps whether it runs"
# One line per step: job, index, id, if, line.
# The row resolver's outputs drive which capability each step runs: work,
# not a decision whether the job runs; that step's id is never a gate.
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  rows=$(yq '(.jobs // {}) | to_entries[] | . as $j
    | ($j.value.steps // []) | to_entries[]
    | $j.key + "\t" + ((.key + 1) | tostring) + "\t" + (.value.id // "-") + "\t"
      + (((.value.if // "-") | sub("\n"; " ")) | sub("\t"; " ")) + "\t"
      + ((.value | line) | tostring)' "$f" 2>/dev/null) || continue
  [ -n "$rows" ] || continue
  jobname=""; ids=(); conds=(); slines=()
  flush_job() {
    local n=${#ids[@]} i ref
    [ "$n" -ge 3 ] || return 0  # passes: a job with no step after the first two has none to gate
    local gates="" g
    for g in "${ids[0]}" "${ids[1]}"; do
      case "$g" in "-" | row | *[!a-zA-Z0-9_-]*) continue ;; esac
      gates="$gates $g"
    done
    [ -n "${gates// /}" ] || return 0  # passes: a job gated by nothing is not judged by this rule
    local clean=1 gated=0 first_line="" first_cond="" gate_ref=""
    i=2
    while [ "$i" -lt "$n" ]; do
      ref=""
      for g in $gates; do
        case "${conds[i]}" in *"steps.$g.outputs."*) ref="$g"; break ;; esac
      done
      if [ -z "$ref" ]; then clean=0; break; fi
      gated=$((gated + 1))
      if [ -z "$first_line" ]; then first_line="${slines[i]}"; first_cond="${conds[i]}"; gate_ref="$ref"; fi
      i=$((i + 1))
    done
    [ "$clean" = 1 ] && [ "$gated" -gt 0 ] || return 0  # passes: not every later step is gated on one output
    finding "$f" "$(line_of "$f" "$first_line" "$first_cond")" "$jobname: every step after the first two is gated on steps.$gate_ref.outputs — a job decides whether it runs before it is given a machine: gate it with a job-level if or give it a matrix from a job's output"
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

# ── 7. every job with steps states its time ───────────────────────────
begin "every job with steps states timeout-minutes; a job-level uses: states none"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  while IFS=$'\t' read -r job has_steps has_uses timeout; do
    [ -n "$job" ] || continue
    line="$(key_line "$f" "$job")"
    if [ "$has_uses" = "true" ] && [ -n "$timeout" ]; then
      finding "$f" "$line" "job $job is a job-level uses: and states timeout-minutes; GitHub reads none there"
    elif [ "$has_steps" = "true" ] && [ -z "$timeout" ]; then
      finding "$f" "$line" "job $job has steps and states no timeout-minutes; a job with no limit runs for six hours"
    fi
  done < <(yq -r '.jobs // {} | to_entries[] | [.key, (.value | has("steps") | tostring), (.value | has("uses") | tostring), ((.value["timeout-minutes"] // "") | tostring)] | @tsv' "$f")
done
end_section "every job with steps states its time"

# ── 8. a workflow with a gate job has one gate ────────────────────────
begin "a workflow with a gate job or rows jobs has one gate job: named gate: <workflow name>, always run, needing every other job"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  rows_keys=$(yq -r '(.jobs // {}) | keys | .[] | select(test("^rows-"))' "$f" 2>/dev/null) || rows_keys=""
  rows_first="${rows_keys%%$'\n'*}"
  anchor="${rows_first:-$(gate_keys "$f" | sed -n 1p)}"
  [ -n "$anchor" ] || continue
  wf_name=$(yq -r '.name // ""' "$f" 2>/dev/null) || wf_name=""
  if [ -z "$wf_name" ]; then
    finding "$f" 1 "a workflow with a gate job or rows jobs has no name; its gate is named gate: <workflow name>"
    continue
  fi
  gate_name="gate: $wf_name"
  if pull_request_types "$f" >/dev/null; then gate_name="$gate_name$GATE_BASE_SUFFIX"; fi
  jobs=$(yq -r '(.jobs // {}) | to_entries[] | .key + "\t" + (.value.name // "")' "$f" 2>/dev/null) || jobs=""
  gates=()
  all_keys=()
  while IFS=$'\t' read -r key jname; do
    [ -n "$key" ] || continue
    all_keys+=("$key")
    if [ "$jname" = "$gate_name" ]; then gates+=("$key"); fi
  done <<<"$jobs"
  if [ "${#gates[@]}" -eq 0 ]; then
    finding "$f" "$(key_line "$f" "$anchor")" "a workflow with a gate job or rows jobs has no job named '$gate_name'"
    continue
  fi
  if [ "${#gates[@]}" -gt 1 ]; then
    for g in "${gates[@]}"; do
      finding "$f" "$(key_line "$f" "$g")" "two jobs are named '$gate_name'; a workflow with a gate job has exactly one gate"
    done
    continue
  fi
  g="${gates[0]}"
  ifv=$(yq -r ".jobs[\"$g\"].if // \"\"" "$f" 2>/dev/null) || ifv=""
  if [ "$ifv" != "always()" ]; then
    finding "$f" "$(key_line "$f" "$g")" "gate job $g must be if: always(), so that it reads the verdict of a failed job above it"
  fi
  needs_list=$(yq -r ".jobs[\"$g\"] | [ (.needs // []) ] | flatten | .[]" "$f" 2>/dev/null) || needs_list=""
  for k in "${all_keys[@]}"; do
    [ "$k" = "$g" ] && continue
    grep -Fxq -- "$k" <<<"$needs_list" || finding "$f" "$(key_line "$f" "$g")" "gate job $g does not need job $k; the gate must need every other job of the workflow"
  done
done
end_section "every workflow with a gate job or rows jobs has its one gate, always run, needing every other job"

# ── 9. a workflow whose rows the plan decides states its schedules ─────────
begin "a workflow with generated rows, whose plan decides their classes, has exactly one weekly and one monthly schedule, and no other"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  calls=$(yq -r '(.jobs // {}) | [.[].steps[]?.uses, .[].uses] | .[] | select(. != null)' "$f" 2>/dev/null) || calls=""
  grep -q 'actions/plan' <<<"$calls" || continue
  # The strangers' workflow runs the rows of a pull request alone, on no schedule.
  [ "$(yq -o=json '.on' "$f" 2>/dev/null | jq -r 'if type == "object" then keys | join(" ") else tostring end')" != pull_request_target ] || continue
  # A manual workflow that only picks a runner (mac-runner-selftest) runs no row of a class.
  rows_keys=$(yq -r '(.jobs // {}) | keys | .[] | select(test("^rows-"))' "$f" 2>/dev/null) || rows_keys=""
  [ -n "$rows_keys" ] || continue
  crons=$(yq -r '(.on.schedule // []) | .[] | .cron' "$f" 2>/dev/null) || crons=""
  total=0
  weekly=0
  monthly=0
  while IFS= read -r cron; do
    [ -n "$cron" ] || continue
    total=$((total + 1))
    read -r _cmin _chour cdom _cmon cdow crest <<<"$cron"
    if [ -z "${cdow:-}" ] || [ -n "${crest:-}" ]; then
      finding "$f" "$(line_of "$f" 1 "$cron")" "schedule '$cron' is not a five-field cron"
    elif [ "$cdom" = '*' ] && [[ "$cdow" =~ ^[0-7]+([,-][0-7]+)*$ ]]; then
      weekly=$((weekly + 1))
    elif [ "$cdom" != '*' ] && [ "$cdow" = '*' ]; then
      monthly=$((monthly + 1))
    else
      finding "$f" "$(line_of "$f" 1 "$cron")" "schedule '$cron' is neither weekly (a weekday, no day of month) nor monthly (a day of month)"
    fi
  done <<<"$crons"
  if [ "$total" -ne 2 ] || [ "$weekly" -ne 1 ] || [ "$monthly" -ne 1 ]; then
    finding "$f" "$(line_of "$f" 1 "schedule:")" "a workflow that calls plan has $total schedule crons, $weekly weekly and $monthly monthly; it needs exactly one weekly and one monthly, and no other"
  fi
done
end_section "every workflow that calls plan has one weekly and one monthly schedule"

# ── 10. a workflow named by name exists ───────────────────────────────
begin "every workflow named by a workflow_run, or by a failure watch's workflows: input, is the name of a workflow file"
watch_re='(^|/)(unattended|absorbed)-failures\.yml(@|$)'
# the name of every workflow file of the repository; a file with no name: is known by its path
known_names=""
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  wname=$(yq -r '.name // ""' "$f" 2>/dev/null) || wname=""
  known_names+="${wname:-$f}"$'\n'
done
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  wr_line=$(line_of "$f" 1 "workflow_run:")
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    grep -Fxq -- "$n" <<<"$known_names" \
      || finding "$f" "$(line_of "$f" "$wr_line" "$n")" "workflow_run names '$n', which is the name of no workflow file in .github/workflows/"
  done < <(yq -r '.on.workflow_run.workflows // [] | .[]' "$f" 2>/dev/null)
  while IFS=$'\t' read -r key uses wfs; do
    [ -n "$key" ] || continue
    [[ "$uses" =~ $watch_re ]] || continue
    IFS=',' read -r -a wnames <<<"$wfs"
    for n in ${wnames[@]+"${wnames[@]}"}; do
      n="${n#"${n%%[! ]*}"}"
      n="${n%"${n##*[! ]}"}"
      [ -n "$n" ] || continue
      if [[ "$n" == *'${{'* ]]; then
        finding "$f" "$(key_line "$f" "$key")" "the workflows: input of job $key is an expression; name its workflows literally"
        continue
      fi
      grep -Fxq -- "$n" <<<"$known_names" \
        || finding "$f" "$(line_of "$f" "$(key_line "$f" "$key")" "$n")" "the workflows: input of job $key names '$n', which is the name of no workflow file in .github/workflows/"
    done
  done < <(yq -r '(.jobs // {}) | to_entries[] | select(.value.uses != null) | .key + "\t" + .value.uses + "\t" + ((.value.with.workflows // "") | tostring)' "$f" 2>/dev/null)
done
end_section "every workflow named by a workflow_run or a failure watch is the name of a workflow file"

# ── 11. a caller grants what the called workflow asks for ─────────────
# permissions_of <file> <job>: the permissions that hold for the job, its own,
# else the workflow's: "read-all", "write-all" or one "<scope> <level>" line
# each. Status 1 when neither states any.
permissions_of() {
  case "$(K="$2" yq -r '.jobs[strenv(K)].permissions // .permissions | tag' "$1")" in
    '!!map') K="$2" yq -r '.jobs[strenv(K)].permissions // .permissions | to_entries | .[] | .key + " " + .value' "$1" ;;
    '!!str') K="$2" yq -r '.jobs[strenv(K)].permissions // .permissions' "$1" ;;
    *) return 1 ;;
  esac
}
# rank <level>: none, read and write as numbers.
rank() { case "$1" in write) echo 2 ;; read) echo 1 ;; *) echo 0 ;; esac; }
# granted <permissions> <scope>: the level the permissions give the scope.
granted() {
  case "$1" in
    write-all) echo write ;;
    read-all) echo read ;;
    *) awk -v scope="$2" '$1 == scope { print $2; found = 1 } END { if (!found) print "none" }' <<<"$1" ;;
  esac
}

begin "every job that calls a reusable workflow grants what that workflow's jobs ask for"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  while IFS=$'\t' read -r job uses; do
    [ -n "$job" ] || continue
    case "$uses" in
      ./.github/workflows/*) callee="${uses#./}"; name="${callee##*/}" ;;
      whuppi/ci/.github/workflows/*@*)
        callee="${uses#whuppi/ci/}"
        callee="$tool_root/${callee%%@*}"
        name="${callee##*/}"
        ;;
      *) continue ;;
    esac
    line="$(line_of "$f" "$(key_line "$f" "$job")" "$uses")"
    if [ ! -f "$callee" ]; then
      finding "$f" "$line" "job $job calls $name, which the release of this tool does not have"
      continue
    fi
    grant="$(permissions_of "$f" "$job")" || continue
    # One line a scope and level asked for, with the first job that asks.
    asked="$(while IFS= read -r called; do
      permissions_of "$callee" "$called" | awk -v job="$called" 'NF { print $1 " " ($2 == "" ? "-" : $2) " " job }'
    done < <(yq -r '.jobs | keys | .[]' "$callee") | awk '!seen[$1 " " $2]++')"
    while read -r scope level called; do
      [ -n "$scope" ] || continue
      case "$scope" in
        read-all | write-all)
          case "$grant" in write-all | "$scope") ;; *) finding "$f" "$line" "job $job does not grant $scope, which job $called of $name asks for; GitHub refuses the run at startup" ;; esac
          continue
          ;;
      esac
      if [ "$(rank "$(granted "$grant" "$scope")")" -lt "$(rank "$level")" ]; then
        finding "$f" "$line" "job $job does not grant $scope: $level, which job $called of $name asks for; GitHub refuses the run at startup"
      fi
    done <<<"$asked"
  done < <(yq -r '(.jobs // {}) | to_entries[] | select(.value.uses != null) | .key + "\t" + .value.uses' "$f")
done
end_section "every called workflow is granted what it asks for"

# ── 12. an edit starts the pull request workflow alone ────────────────
begin "the workflow that calls pull-request.yml takes an edit, has a gate and no rows; no other workflow with a gate takes an edit or a label"
gated_on_pr=()
callers=()
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  types="$(pull_request_types "$f")" || continue
  line="$(line_of "$f" 1 "pull_request:")"
  # A gate's name on a draft is not the required one, so a run must start when the
  # pull request becomes ready, and one when it becomes a draft again, which ends
  # the rows of the run before it. A list of types replaces GitHub's three, so
  # those are named too.
  if [ -n "$(gate_keys "$f")" ]; then
    for t in opened synchronize reopened ready_for_review converted_to_draft; do
      grep -Fxq -- "$t" <<<"$types" \
        || finding "$f" "$line" "a workflow with a gate does not run on $t; its pull_request types name opened, synchronize, reopened, ready_for_review and converted_to_draft"
    done
  fi
  if calls_pull_request "$f"; then
    callers+=("$f")
    for t in opened synchronize reopened edited; do
      grep -Fxq -- "$t" <<<"$types" \
        || finding "$f" "$line" "the workflow calls pull-request.yml and does not run on $t; its pull_request types are opened, synchronize, reopened and edited"
    done
    [ -n "$(gate_keys "$f")" ] \
      || finding "$f" "$line" "the workflow calls pull-request.yml and has no gate job; without one no rule can require what it judges"
    rows_keys=$(yq -r '(.jobs // {}) | keys | .[] | select(test("^rows-"))' "$f" 2>/dev/null) || rows_keys=""
    [ -z "$rows_keys" ] \
      || finding "$f" "$(key_line "$f" "${rows_keys%%$'\n'*}")" "the workflow calls pull-request.yml, which every edit starts, and has rows jobs; rows belong to a workflow that an edit does not start"
    continue
  fi
  [ -n "$(gate_keys "$f")" ] || continue
  gated_on_pr+=("$f")
  if grep -Fxq edited <<<"$types"; then
    finding "$f" "$(line_of "$f" "$line" "edited")" "a workflow with a gate runs on edited; an edit changes nothing its jobs read, and what a pull request says is judged by the workflow that calls pull-request.yml"
  fi
  for t in labeled unlabeled; do
    grep -Fxq "$t" <<<"$types" || continue
    finding "$f" "$(line_of "$f" "$line" "$t")" "a workflow with a gate runs on $t; GitHub's required checks read the newest run of a commit, so a label's run would stand in for the run of the push. The plan reads the labels itself: a test label counts from the next run on"
  done
done
if [ "${#gated_on_pr[@]}" -gt 0 ] && [ "${#callers[@]}" -eq 0 ]; then
  finding "${gated_on_pr[0]}" 1 "the repository has a gate on pull_request and no workflow that calls pull-request.yml; nothing judges a pull request's title, its branches and the rules of its base"
fi
if [ "${#callers[@]}" -gt 1 ]; then
  for f in "${callers[@]}"; do
    finding "$f" 1 "${#callers[@]} workflows call pull-request.yml; exactly one does"
  done
fi
end_section "an edit starts the workflow that calls pull-request.yml, and no other workflow with a gate"

# ── 22. rows of a workflow of one's own wait for a ready pull request ──
begin "a job that takes rows of a check runs on no draft pull request"
# The lines of a rows-of block are a job's matrix, which the support tool can write;
# whether the job runs at all is the job's own key, which it cannot.
draft_clause='github.event.pull_request.draft != true'
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  types="$(pull_request_types "$f")" || continue
  takers="$(awk '/^  [A-Za-z0-9_-]+:[[:space:]]*$/ { job = $1; sub(/:$/, "", job) }
    /^[[:space:]]*# support:begin rows-of-/ { print job }' "$f" | sort -u)"
  [ -n "$takers" ] || continue
  if [ -z "$(gate_keys "$f")" ]; then  # a gate's workflow is held to its types above
    for t in opened synchronize reopened ready_for_review converted_to_draft; do
      grep -Fxq -- "$t" <<<"$types" \
        || finding "$f" "$(line_of "$f" 1 "pull_request")" "a workflow that runs rows does not run on $t, so a pull request that becomes ready gets no run; its pull_request types name opened, synchronize, reopened, ready_for_review and converted_to_draft"
    done
  fi
  while IFS= read -r key; do
    cond="$(yq -r ".jobs[\"$key\"].if // \"\"" "$f" 2>/dev/null | tr '\n' ' ')"
    cond="${cond#*\$\{\{}" cond="${cond%\}\}*}"
    # What stands in parentheses can be passed by; the clause and every `||` are read outside them.
    while [[ "$cond" == *"("*")"* ]]; do cond="$(sed -E 's/\([^()]*\)//g' <<<"$cond")"; done
    [[ "$cond" != *'||'* && "$cond" =~ (^[[:space:]]*|\&\&[[:space:]]*)"$draft_clause"([[:space:]]*$|[[:space:]]*\&\&) ]] \
      || finding "$f" "$(key_line "$f" "$key")" "job $key runs its rows on a draft pull request; write if: $draft_clause, alone or joined to the rest with && (a schedule and a run by hand have no pull request, and pass it)"
  done <<<"$takers"
done
end_section "no job runs rows on a draft pull request"

# ── 13. an upload to pub.dev is of a checked archive ──────────────────
begin "an upload to pub.dev is of an archive that was checked"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  while IFS= read -r words; do
    grep -E '(^|[[:space:]])pub[[:space:]]+publish([[:space:]]|$)' <<<"$words" >/dev/null || continue
    if grep -E '[[:space:]](--dry-run|-n|--from-archive|--to-archive)([[:space:]=]|$)' <<<"$words" >/dev/null; then continue; fi
    finding "$f" "$(line_of "$f" 1 "$words")" "it uploads an archive that nothing looked at; let make archive (tool/check_archive.sh) build and check the file, and upload that file with pub publish --from-archive"
  done < <(yq -r '(.jobs // {}) | .[] | (.steps // [])[] | .run // ""' "$f" 2>/dev/null)
  if grep -E '^whuppi/ci/\.github/workflows/release\.yml@' <<<"$(yq -r '(.jobs // {}) | .[] | .uses // ""' "$f" 2>/dev/null)" >/dev/null \
     && ! make -n archive >/dev/null 2>&1; then
    finding "$f" "$(line_of "$f" 1 "whuppi/ci/.github/workflows/release.yml@")" "the shared release runs make archive, which this repository's Makefile does not have; docs/UPDATING.md of whuppi/ci, \"Moving to 17.0.0\", has the target"
  fi
done
end_section "every upload names a checked archive, and a caller of the shared release has make archive"

# ── 14. a row written by hand has the time of a generated one ─────────
begin "a row written by hand ends before its job"
report_minutes="$(sed -n 's/^const int reportMinutes = \([0-9]*\);$/\1/p' "$tool_root/tool/support_matrix/lib/src/types.dart")"
[ -n "$report_minutes" ] || { echo "lint_workflows: no reportMinutes in the support tool" >&2; exit 2; }
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  while IFS=$'\t' read -r key job_minutes row; do
    [ -n "$key" ] || continue
    row_minutes="$(jq -r '.timeout_minutes // ""' <<<"$row" 2>/dev/null)" || continue
    case "$job_minutes$row_minutes" in *[!0-9]*) continue ;; esac
    [ -n "$row_minutes" ] && [ -n "$job_minutes" ] || continue
    [ "$((row_minutes + report_minutes))" -le "$job_minutes" ] \
      || finding "$f" "$(line_of "$f" "$(key_line "$f" "$key")" "timeout-minutes:")" "the job ends after $job_minutes minutes and its row after $row_minutes; the job needs $((row_minutes + report_minutes)), so that a hung target is a failed step with its log"
  done < <(yq -r '(.jobs // {}) | to_entries[] | .key as $k | (.value."timeout-minutes" // "") as $m | (.value.steps // [])[] | select((.uses // "") | test("actions/row(-run)?(@|$)")) | [$k, $m, (.with.row // "" | sub("\n"; " "))] | join("\t")' "$f" 2>/dev/null)
done
end_section "every job that runs a row as text outlives it by $report_minutes minutes"

# ── 15. nothing writes the Actions cache ──────────────────────────────
begin "every outside action has a line in tool/outside_actions.txt, and meets it"
outside_table="$tool_root/tool/outside_actions.txt"
[ -f "$outside_table" ] || { echo "lint_workflows: no $outside_table" >&2; exit 2; }
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in
    .github/workflows/*.yml | .github/workflows/*.yaml | action.yml | action.yaml | */action.yml | */action.yaml) ;;
    *) continue ;;
  esac
  # One line per use: the action, then its inputs as |name=value|name=value|.
  while IFS=$'\t' read -r uses with; do
    case "$uses" in '' | ./* | whuppi/ci/* | docker://*) continue ;; esac
    action="${uses%%@*}"
    line="$(line_of "$f" 1 "$uses")"
    row="$(awk -F'\t' -v a="$action" '$1 == a { print $2 "\t" $3; exit }' "$outside_table")"
    verdict="${row%%$'\t'*}"
    value="${row#*$'\t'}"
    case "$verdict" in
      none) ;;
      refused) finding "$f" "$line" "$action writes the GitHub Actions cache, which no repository uses: $value" ;;
      needs)
        [[ "$with" == *"|$value|"* ]] ||
          finding "$f" "$line" "$action caches by default in the GitHub Actions cache, which no repository uses: give it the input ${value%%=*}: ${value#*=}" ;;
      without)
        for name in $value; do
          [[ "$with" != *"|$name="* ]] ||
            finding "$f" "$line" "the input $name of $action writes the GitHub Actions cache, which no repository uses: take it off"
        done ;;
      *) finding "$f" "$line" "$action has no line in tool/outside_actions.txt of whuppi/ci: say there how it caches" ;;
    esac
  done < <(yq -r '(.jobs[] | select(has("uses")) | .uses + "\t|"), ((.jobs[].steps[], .runs.steps[]) | select(has("uses")) | .uses + "\t|" + ((.with // {}) | to_entries | map(.key + "=" + (.value | tostring | sub("\n"; " ")) + "|") | join("")))' "$f" 2>/dev/null)
done
end_section "nothing here writes the Actions cache"

# ── 16. an environment a job names is stated ──────────────────────────
# environment_names <file>: one line a job that names an environment, or that
# calls the shared release.yml with a branch: "<job> TAB <line> TAB <expression>".
environment_names() {
  yq -o=json '.' "$1" 2>/dev/null | jq -r '
    (.jobs // {}) | to_entries[] | .key as $k | .value as $j
    | ( ($j.environment // empty | if type == "object" then .name else . end),
        (select(($j.uses // "") | test("^(\\./|whuppi/ci/)\\.github/workflows/release\\.yml(@|$)")) | $j.with.branch // empty) )
    | $k + "\t" + tostring'
}

# release_branches <file>: the names an expression environment of this workflow
# can take: the branches its push runs on and the choices of its branch input.
# Status 1 when the file does not say them literally.
release_branches() {
  local names
  names="$(yq -r '(.on.push.branches // [])[], (.on.workflow_dispatch.inputs.branch.options // [])[]' "$1" 2>/dev/null)"
  [ -n "$names" ] || return 1
  case "$names" in *[*?\[]*) return 1 ;; esac
  sort -u <<<"$names"
}

# called_only <file>: status 0 when workflow_call is the workflow's one trigger,
# so the names of its environments are the caller's.
called_only() {
  [ "$(yq -o=json '.on' "$1" 2>/dev/null | jq -r 'if type == "object" then keys | join(" ") elif type == "array" then join(" ") else . end')" = workflow_call ]
}

# started_by_hand <file>: status 0 when workflow_dispatch is the one trigger.
started_by_hand() {
  [ "$(yq -o=json '.on' "$1" 2>/dev/null | jq -r 'if type == "object" then keys | join(" ") elif type == "array" then join(" ") else . end')" = workflow_dispatch ]
}

ref_expression='^\$\{\{[[:space:]]*github\.ref_name[[:space:]]*\}\}$'
branch_expression='^\$\{\{[[:space:]]*(inputs\.branch([[:space:]]*\|\|[[:space:]]*github\.ref_name)?|github\.ref_name)[[:space:]]*\}\}$'

begin "every environment a job names is stated in .github/reviews.yml"
stated='{}'
stated_errors="$(environments_stated . 2>&1 >/dev/null)" || true
if [ -n "$stated_errors" ]; then
  while IFS= read -r line; do
    finding .github/reviews.yml 1 "$line"
  done <<<"$stated_errors"
else
  stated="$(environments_stated .)"
fi
is_stated() { jq -e --arg n "$1" 'keys | any(ascii_downcase == ($n | ascii_downcase))' <<<"$stated" >/dev/null; }
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  [ -z "$stated_errors" ] || break
  while IFS=$'\t' read -r job name; do
    [ -n "$job" ] && [ -n "$name" ] || continue
    line="$(line_of "$f" "$(key_line "$f" "$job")" "$name")"
    if [[ "$name" == *'${{'* ]]; then
      called_only "$f" && continue
      # A person picks the branch of a run they start, so the name is any
      # environment the file states; the live comparison finds another.
      if [[ "$name" =~ $ref_expression ]] && started_by_hand "$f"; then
        [ "$stated" != '{}' ] || finding "$f" "$line" "job $job names the environment of the branch a person picks, and .github/reviews.yml states no environment"
        continue
      fi
      if ! [[ "$name" =~ $branch_expression ]] || ! names="$(release_branches "$f")"; then
        finding "$f" "$line" "job $job names an environment by an expression the lint cannot read; use inputs.branch or github.ref_name, and list the branches under on.push.branches or the branch input's options"
        continue
      fi
    else
      names="$name"
    fi
    while IFS= read -r n; do
      is_stated "$n" || finding "$f" "$line" "job $job names the environment $n, which .github/reviews.yml does not state; state it under environments: with its reviewers"
    done <<<"$names"
  done < <(environment_names "$f")
done
end_section "every environment named is stated"

# ── 17. a release or a deploy runs in a stated environment ────────────
# What a job does says whether it releases or deploys, never its file's name: a
# step that runs the release tool or release.sh in a mode that writes, gh release
# create/upload/edit/delete, a pub publish that is no dry run, deploy.sh, a docker
# push, or make deploy, release or publish. Such a job names a stated environment,
# whose reviewers check_environments.sh holds against GitHub, or needs one that
# does. A job of uses: is judged in the called file.
begin "every job that releases or deploys names a stated environment, or waits for a job that does"
releasing_jobs() {
  yq -o=json '.' "$1" | jq -r '
    def writes:
      test("release\\.sh.*--(discover|update-tag-hashes|add-git-install|add-pub-install)")
      or test("\\bgh release (create|upload|edit|delete)\\b")
      or (test("\\bpub publish\\b") and (test("(^|\\s)(--dry-run|-n)(\\s|$)") | not))
      or test("\\bdeploy\\.sh\\b")
      or test("\\bdocker (compose )?push\\b|\\bdocker (buildx )?build\\b.*--push\\b")
      or test("\\bmake( +(-[^ ]+|[A-Za-z_][A-Za-z0-9_]*=[^ ]*))* +(deploy|release|publish)( |;|&|$)");
    (.jobs // {}) | to_entries[] | select(.value.steps) | .key as $k
    | [ .value.steps[]
        | (select((.uses // "") | test("actions/release-tool(@|$)")) | (.with // {}).mode // ""
           | select(test("^--(discover|update-tag-hashes|add-git-install|add-pub-install)$"))
           | "the release tool in mode " + .),
          ((.run // "") | gsub("\\\\\n"; " ") | split("\n")[] | select(writes)
           | gsub("^\\s+|\\s+$"; "")) ]
    | select(length > 0) | $k + "\t" + .[0]'
}
# approved <file> <job>: the job names a stated environment.
approved() {
  local name
  name="$(yq -o=json '.' "$1" | jq -r --arg k "$2" '.jobs[$k].environment // empty | if type == "object" then .name else . end')"
  [ -n "$name" ] || return 1
  if [[ "$name" == *'${{'* ]]; then return 0; fi  # passes: rule 16 holds its names
  is_stated "$name"
}
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  [ -z "$stated_errors" ] || break
  approved_jobs=" "
  all_jobs="$(yq -r '(.jobs // {}) | keys | .[]' "$f" 2>/dev/null)"
  while IFS= read -r job; do
    [ -n "$job" ] || continue
    approved "$f" "$job" && approved_jobs="$approved_jobs$job "
  done <<<"$all_jobs"
  # A job that needs an approved job waits too, unless its if: runs it after a
  # refusal.
  grew=true
  while [ "$grew" = true ]; do
    grew=false
    while IFS= read -r job; do
      [ -n "$job" ] || continue
      case "$approved_jobs" in *" $job "*) continue ;; esac
      cond="$(K="$job" yq -r '.jobs[strenv(K)].if // ""' "$f" 2>/dev/null)"
      case "$cond" in *'always()'* | *'cancelled()'* | *'failure()'*) continue ;; esac
      for need in $(K="$job" yq -r '.jobs[strenv(K)].needs // [] | [.] | flatten | .[]' "$f" 2>/dev/null); do
        case "$approved_jobs" in *" $need "*) approved_jobs="$approved_jobs$job "; grew=true; break ;; esac
      done
    done <<<"$all_jobs"
  done
  while IFS=$'\t' read -r job command; do
    [ -n "$job" ] || continue
    case "$approved_jobs" in *" $job "*) continue ;; esac
    finding "$f" "$(key_line "$f" "$job")" "job $job releases or deploys ($command) and names no stated environment: give it one of .github/reviews.yml, or make it need a job that has one"
  done < <(releasing_jobs "$f")
done
end_section "every release and deploy waits for its environment"

# ── 18. whuppi has one switch ─────────────────────────────────────────
begin "in a repository of whuppi, the virtual Macs have one switch, the model's"
owner="${GITHUB_REPOSITORY_OWNER:-}"
if [ -z "$owner" ]; then
  owner="$(git remote get-url origin 2>/dev/null | sed -n 's#^.*github\.com[:/]\([^/]*\)/.*$#\1#p')" || owner=""
fi
if [ "$owner" = whuppi ]; then
  for f in ${wf_files[@]+"${wf_files[@]}"}; do
    while IFS= read -r key; do
      [ -n "$key" ] || continue
      finding "$f" "$(line_of "$f" 1 "virtual-macs:")" "it passes virtual-macs; the switch of the virtual Macs is virtual_macs in tool/support.yaml, alone"
    done < <(yq -r '(.jobs // {}) | .[] | (.steps // [])[] | select((.uses // "") | test("^whuppi/ci/actions/(plan|row|row-setup)@")) | (.with // {}) | keys[] | select(. == "virtual-macs")' "$f" 2>/dev/null)
  done
fi
end_section "no workflow names another switch"

# ── 19. a Mac job is a row the model writes ───────────────────────────
# A label of the claimed system of places.json (the Macs) in a runs-on, a matrix
# runner or a runner input, outside a support:begin block, is a Mac job the
# switch of the virtual Macs never moves. The index into a plan's runners is the plan's answer, which the
# switch and an own machine decide, so it is left alone.
begin "no Mac label is written by hand: a Mac job is a row the model writes"
mac_labels="$(jq -r '.claimed_os as $os | .labels | to_entries[] | select(.value.os == $os) | .key' "$tool_root/tool/support_matrix/data/places.json")"
[ -n "$mac_labels" ] || { echo "lint_workflows: no label of the claimed system in the places file" >&2; exit 2; }
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  # The blocks the model writes are blanked, which keeps every line in place.
  by_hand="$(awk '
    /^[[:space:]]*# support:end / { inblock = 0 }
    inblock { print ""; next }
    /^[[:space:]]*# support:begin / { inblock = 1 }
    { print }
  ' "$f")"
  while IFS= read -r value; do
    [ -n "$value" ] || continue
    for label in $mac_labels; do
      if [[ "$value" == *'${{'* ]]; then
        rest="$(sed -E "s/outputs\.runners\)\[[^]]*\]//g" <<<"$value")"
        [[ "$rest" == *"'$label'"* ]] || continue
      else
        [ "$value" = "$label" ] || continue
      fi
      finding "$f" "$(line_of "$f" 1 "$label")" "$label is a Mac label written by hand; the model writes a Mac job: a row of tool/support.yaml, written into this workflow with also_in or only_in"
    done
  done < <(yq -o=json '.' <<<"$by_hand" 2>/dev/null | jq -r '
    (.on // {} | objects | [.workflow_dispatch, .workflow_call] | .[] | objects | .inputs.runner // empty
      | (.default, (.options // [])[])),
    ((.jobs // {}) | .[] | objects
      | ([.["runs-on"]] | .. | strings),
        ([.strategy.matrix.runner? // empty] | .. | strings),
        ((.strategy.matrix.include? // []) | if type == "array" then .[] | objects | .runner // empty else empty end))
    | strings' | LC_ALL=C sort -u)
done
end_section "no Mac label is written by hand"

# ── 21. a call gives an action what it declares ───────────────────────
# GitHub only warns about an input an action does not declare, and runs it with the
# default; a composite action does not enforce `required`. A call of whuppi/ci is
# compared with the action.yml of the whuppi/ci this script is in, the one the
# repository pins; a call of the repository's own action with that file.
begin "every call of an action passes inputs it declares, and every one it requires"
for f in ${all_files[@]+"${all_files[@]}"}; do
  case "$f" in
    action.yml | action.yaml | */action.yml | */action.yaml) steps='(.runs.steps // [])[]' ;;
    .github/workflows/*.yml | .github/workflows/*.yaml) steps='(.jobs // {})[] | (.steps // [])[]' ;;
    *) continue ;;
  esac
  calls="$(yq -o=json '.' "$f" 2>/dev/null | jq -c "[$steps | select((.uses // \"\") | test(\"^(whuppi/ci/actions/|\\\\./)\")) | {uses, with: ((.with // {}) | keys)}] | .[]")" || { finding "$f" 1 "the calls of its steps could not be read, so none was checked"; continue; }
  [ -n "$calls" ] || continue
  while IFS= read -r call; do
    uses="$(jq -r '.uses' <<<"$call")"
    case "$uses" in
      whuppi/ci/*) dir="${uses#whuppi/ci/}"; dir="$tool_root/${dir%@*}" ;;
      *) dir="./${uses#./}" ;;
    esac
    line="$(line_of "$f" 1 "$uses")"
    file="$dir/action.yml"
    [ -f "$file" ] || file="$dir/action.yaml"
    if [ ! -f "$file" ]; then
      case "$uses" in
        whuppi/ci/*) finding "$f" "$line" "$uses names no action of the pinned whuppi/ci" ;;
      esac
      continue
    fi
    inputs="$(yq -o=json '.inputs // {}' "$file")"
    while IFS= read -r what; do
      [ -n "$what" ] || continue
      finding "$f" "$line" "$uses $what"
    done < <(jq -r --argjson inputs "$inputs" '
      (.with[] | . as $k | select($inputs | has($k) | not) | "is given the input \($k), which it does not declare"),
      (. as $c | $inputs | to_entries[] | select(.value.required == true and (.value | has("default") | not) and (.key as $k | $c.with | index($k) | not))
        | "is not given the input \(.key), which it requires")' <<<"$call")
  done <<<"$calls"
done
end_section "every call passes what the action declares"

# ── 20. the strangers' road holds nothing ─────────────────────────────
# Why each is asked: docs/ARCHITECTURE.md, "A stranger's rows that need the key".
# The checks of the text are a net for mistakes, not a wall: a curl of a tarball
# passes. The wall is that the job the support tool writes has one step.
begin "a workflow on pull_request_target with rows holds nothing but the image key"
reviews='{}'
[ -f .github/reviews.yml ] && reviews="$(yq -o=json '.' .github/reviews.yml 2>/dev/null || echo '{}')"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  json="$(yq -o=json '.' "$f" 2>/dev/null)" || continue
  jq -e '(.on // {}) | if type == "object" then has("pull_request_target") elif type == "array" then index("pull_request_target") != null else . == "pull_request_target" end' <<<"$json" >/dev/null || continue
  jq -e '[.jobs // {} | .[] | (.steps // [])[] | (.uses // "") | select(test("actions/row(-setup|-run)?(@|$)"))] | length > 0' <<<"$json" >/dev/null ||
    grep -qE '^[[:space:]]*# support:begin strangers-rows[[:space:]]*$' "$f" || continue
  # Captured first: a check that did not run is a finding, never a pass.
  if ! found="$(jq -r --argjson reviews "$reviews" '
    (.permissions // null) as $top
    | ($top | if . == "write-all" then ["write-all\tpermissions"]
        elif type == "object" then [to_entries[] | select(.value == "write") | "the workflow grants \(.key): write, and a stranger\u0027s code runs in it\t\(.key): write"]
        else [] end)[],
      (if $top != {} then "the workflow states no permissions: {} at its top, so a job that states none takes the repository\\u0027s default\tpermissions" else empty end),
      ((del(.jobs) | tojson | [scan("secrets\\.([A-Za-z0-9_-]+)") | .[0]] | unique | .[])
        | select(. != "GITHUB_TOKEN") | "the workflow reads the secret \(.) outside a job, where no approval holds it\tsecrets.\(.)"),
      ((.jobs // {}) | to_entries[] | .key as $k | .value as $j
        | (($j.permissions // null) | if . == "write-all" then ["job \($k) grants write-all\tpermissions"]
             elif type == "object" then [to_entries[] | select(.value == "write") | "job \($k) grants \(.key): write, and a stranger\u0027s code runs in it\t\(.key): write"]
             else [] end)[],
          (if ($j.permissions | type) != "object" then "job \($k) states no permissions map\t\($k):" else empty end),
          (if $j.environment == null then
             ($j | tojson | [scan("secrets\\.([A-Za-z0-9_-]+)") | .[0]] | unique | .[]
              | select(. != "GITHUB_TOKEN") | "job \($k) reads the secret \(.) and names no environment, so no approval holds it\tsecrets.\(.)")
           else empty end),
          (if $j.environment != null and ([$j.steps // [] | .[] | (.uses // "") | select(test("actions/row(-setup|-run)?(@|$)"))] | length > 0) then
             ($j.environment | if type == "object" then .name else . end) as $e
             | ($reviews.environments[$e].reviewers // null) as $r
             | if ($r | type) == "array" and ($r | length) > 0 then empty
               else "job \($k) runs a stranger\\u0027s rows in the environment \($e), which .github/reviews.yml states with no list of reviewers\t\($e)" end
           else empty end),
          ($j.steps // [] | .[] | (.uses // empty) as $u
             | if ($u | test("^actions/checkout@")) then "job \($k) checks a tree out on the runner; the machine fetches it itself\t\($u)"
               elif ($u | test("^whuppi/ci/") or test("@[0-9a-f]{40}$")) then empty
               else "job \($k) uses \($u), which is neither whuppi/ci\u0027s nor pinned to a commit\t\($u)" end),
          ($j.steps // [] | .[] | (.run // empty) | select(test("\\bgit +(clone|fetch|checkout|pull)\\b|\\bgh +(pr +checkout|repo +clone)\\b"))
             | "job \($k) brings a tree onto the runner with a command\t\(split("\n")[0])"),
          ($j | tojson | [scan("secrets\\.([A-Za-z0-9_-]+)") | .[0]] | unique | .[]
             | select((test("^[A-Z0-9]+_VM_IMAGE_KEY$") | not) and . != "GITHUB_TOKEN")
             | "job \($k) reads the secret \(.), and this road holds the image key alone\tsecrets.\(.)"),
          (select($j.secrets == "inherit") | "job \($k) hands every secret on (secrets: inherit)\tsecrets: inherit"),
          (select([$j.steps // [] | .[] | (.uses // "") | select(test("actions/row(-setup|-run)?(@|$)"))] | length > 0)
             | (if $j.environment == null then "job \($k) runs a stranger\u0027s rows and names no environment, whose approval holds them\t\($k):" else empty end),
               ($j.steps[] | select((.uses // "") | test("actions/row(-setup|-run)?(@|$)"))
                 | if (.with["source-commit"] // "") != "${{ github.event.pull_request.head.sha }}" then
                     "job \($k) runs a row whose source-commit is not the pull request\u0027s head (${{ github.event.pull_request.head.sha }}), so it would not run what the pull request holds\t\(.uses)"
                   else empty end)))
    ' <<<"$json")"; then
    finding "$f" 1 "the road's check did not run on this file (jq failed above)"
    continue
  fi
  while IFS=$'\t' read -r what text; do
    [ -n "$what" ] || continue
    finding "$f" "$(line_of "$f" 1 "$text")" "$what"
  done <<<"$found"
done
end_section "no workflow with a stranger\u0027s rows holds anything else"

echo ""
if [ "$status" -eq 0 ]; then
  echo "Workflow rules passed."
else
  echo "Workflow rules FAILED." >&2
fi
exit "$status"  # passes: 1 when a rule found something
