#!/usr/bin/env bash
# Checks the composite actions and the workflows of a repository for logic in YAML, one form for job names, a runner word that a generated row gives, and no row typed by hand. Each rule prints every finding as <file>:<line>: <what>; the exit status is 1 when any rule has a finding, so one run shows everything that is wrong.
#
#   1. no logic in YAML — a run: block of a composite action (any action.yml or
#        action.yaml that git lists) and of a workflow has no control flow (if,
#        for, while, until, case or function), no function definition and no
#        GitHub expression in its text. Values pass through env:, and logic
#        lives in a script with a test beside it.
#   2. a job name has one form — a job with steps is named by its generated row
#        (${{ matrix.name }}) or as <kind>: <what>, with a kind of lower-case
#        letters, digits and hyphens. Every workflow with a trigger other than
#        workflow_call alone is read; a job with a job-level uses: has no steps.
#   3. no typed row — a strategy.matrix.include row outside a
#        "# support:begin" and "# support:end" pair is a finding, whatever its
#        keys: a generated matrix is written from tool/support.yaml, never by hand.
#   4. a runner word is a generated row's — a job name that ends in (<word>) has
#        <word> as the tail of a generated row's name; a (${{ matrix.<key> }})
#        tail takes each value of <key> in the generated rows. A parenthesised
#        tail in a repository with no generated row is a finding.
#   5. a job given a machine has work — in a job of three or more steps, when
#        every step after the first two is gated on an output of one of them,
#        the job decides after its runner has started; it gates with a job-level
#        if, or takes its matrix from a job's output.
#   6. max-parallel belongs to a one-at-a-time job — a strategy.max-parallel key
#        is a finding unless the job holds a matrix-<class>-one-at-a-time block,
#        and such a job holds max-parallel: 1.
#   7. every job with steps states its time — a job with steps has a
#        timeout-minutes; a job with a job-level uses: has none; a value that
#        reads matrix.<key> needs every include row of that job to hold <key>.
#        An expression value passes.
#   8. a workflow with row classes has one gate — a workflow with a job keyed
#        rows-* has exactly one job named "gate: <the workflow's name>", with
#        if: always(), and that job needs every other job of the workflow.
#   9. a workflow that runs the row classes states its schedules — a workflow
#        that calls actions/run-classes has exactly two schedule crons: one
#        weekly (a weekday, no day of month) and one monthly (a day of month).
#
# Files are read from git (tracked and new files that are not ignored), so a
# file that is not added yet is linted too. The script needs yq and refuses to
# run without it, since a run: block's extent and a row's keys are never read
# by pattern. It needs no file of whuppi/ci, so it runs at any repository's root.
#
# Usage: lint_workflows.sh [root]    (default: the git top level)
set -uo pipefail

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
begin "every job with steps has one name form (workflows with a trigger other than workflow_call)"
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
  rows=$(yq '(.jobs // {}) | to_entries[] | select(.value.steps) | (((.value.name // .value) | line) | tostring) + "\t" + .key + "\t" + (.value.name // "")' "$f" 2>/dev/null) || rows=""
  while IFS=$'\t' read -r line key jname; do
    [ -n "$key" ] || continue
    if [ -z "$jname" ]; then
      finding "$f" "$(key_line "$f" "$key")" "job $key has steps and no name; name it by its generated row or as <kind>: <what>"
    elif [ "$jname" != '${{ matrix.name }}' ] && ! [[ "$jname" =~ $kind_re ]]; then
      finding "$f" "$(line_of "$f" "$line" "$jname")" "job $key is named '$jname'; name it by its generated row or as <kind>: <what>, with a lower-case kind"
    fi
  done <<<"$rows"
done
end_section "every job with steps has one name form"

# ── 3. no typed row ────────────────────────────────────────────
begin "no strategy.matrix.include row outside the markers of a generated matrix"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  # Blank the marker blocks line for line, so every other line keeps its number
  # and the finding's line is the file's own.
  tmp="$(mktemp)" || { finding "$f" 1 "cannot make a temp file to read the markers"; continue; }
  awk '
    /^[[:space:]]*# support:end/ { inblock = 0; print ""; next }
    /^[[:space:]]*# support:begin/ { inblock = 1; print ""; next }
    inblock { print ""; next }
    { print }
  ' "$f" > "$tmp"
  rows=$(yq '(.jobs // {}) | to_entries[] | .value | (.strategy.matrix.include // [])[] | (((. | line) | tostring) + "\t" + ((to_entries | .[0].value) | tostring))' "$tmp" 2>/dev/null) || rows=""
  rm -f "$tmp"
  while IFS=$'\t' read -r rline rtext; do
    [ -n "$rline" ] || continue
    finding "$f" "$(line_of "$f" "$rline" "$rtext")" "a row is typed outside the markers of a generated matrix; add the row to tool/support.yaml"
  done <<<"$rows"
done
end_section "no row is typed outside the markers"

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

# ── 4. a runner word is a generated row's ─────────────────────────────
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

# ── 5. a job that is given a machine has work ─────────────────────────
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
    [ "$n" -ge 3 ] || return 0
    local gates="" g
    for g in "${ids[0]}" "${ids[1]}"; do
      case "$g" in "-" | row | *[!a-zA-Z0-9_-]*) continue ;; esac
      gates="$gates $g"
    done
    [ -n "${gates// /}" ] || return 0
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
    [ "$clean" = 1 ] && [ "$gated" -gt 0 ] || return 0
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

# ── 6. max-parallel belongs to a one-at-a-time job ────────────────────
begin "max-parallel appears only on a job holding a one-at-a-time block, and holds 1 there"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  hits="$(awk '
    function report() {
      if (mpl && !oa)
        print mlline "\t" "max-parallel on a job that holds no one-at-a-time matrix block; the one-machine bound belongs to a walk row only"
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

# ── 7. every job with steps states its time ───────────────────────────
begin "every job with steps states timeout-minutes; a job-level uses: states none; matrix.<key> reaches every row"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  while IFS=$'\t' read -r job has_steps has_uses timeout; do
    [ -n "$job" ] || continue
    line="$(key_line "$f" "$job")"
    if [ "$has_uses" = "true" ] && [ -n "$timeout" ]; then
      finding "$f" "$line" "job $job is a job-level uses: and states timeout-minutes; GitHub reads none there"
    elif [ "$has_steps" = "true" ] && [ -z "$timeout" ]; then
      finding "$f" "$line" "job $job has steps and states no timeout-minutes; a job with no limit runs for six hours"
    fi
    if [[ "$timeout" =~ ^\$\{\{\ matrix\.([A-Za-z0-9_-]+)\ \}\}$ ]]; then
      key="${BASH_REMATCH[1]}"
      lacking="$(yq -r ".jobs[\"$job\"].strategy.matrix.include[] | select(has(\"$key\") | not) | (.name // \"an unnamed row\")" "$f" 2>/dev/null || true)"
      while IFS= read -r row; do
        [ -n "$row" ] || continue
        finding "$f" "$line" "job $job takes timeout-minutes from matrix.$key, and its row \"$row\" holds no $key"
      done <<<"$lacking"
    fi
  done < <(yq -r '.jobs // {} | to_entries[] | [.key, (.value | has("steps") | tostring), (.value | has("uses") | tostring), ((.value["timeout-minutes"] // "") | tostring)] | @tsv' "$f")
done
end_section "every job with steps states its time, and every row holds the key it reads"

# ── 8. a workflow with row classes has one gate ───────────────────────
begin "a workflow with rows jobs has one gate job: named gate: <workflow name>, always run, needing every other job"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  rows_keys=$(yq -r '(.jobs // {}) | keys | .[] | select(test("^rows-"))' "$f" 2>/dev/null) || rows_keys=""
  rows_first="${rows_keys%%$'\n'*}"
  [ -n "$rows_first" ] || continue
  wf_name=$(yq -r '.name // ""' "$f" 2>/dev/null) || wf_name=""
  if [ -z "$wf_name" ]; then
    finding "$f" 1 "a workflow with rows jobs has no name; its gate is named gate: <workflow name>"
    continue
  fi
  gate_name="gate: $wf_name"
  jobs=$(yq -r '(.jobs // {}) | to_entries[] | .key + "\t" + (.value.name // "")' "$f" 2>/dev/null) || jobs=""
  gates=()
  all_keys=()
  while IFS=$'\t' read -r key jname; do
    [ -n "$key" ] || continue
    all_keys+=("$key")
    if [ "$jname" = "$gate_name" ]; then gates+=("$key"); fi
  done <<<"$jobs"
  if [ "${#gates[@]}" -eq 0 ]; then
    finding "$f" "$(key_line "$f" "$rows_first")" "a workflow with rows jobs has no job named '$gate_name'"
    continue
  fi
  if [ "${#gates[@]}" -gt 1 ]; then
    for g in "${gates[@]}"; do
      finding "$f" "$(key_line "$f" "$g")" "two jobs are named '$gate_name'; a workflow with rows jobs has exactly one gate"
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
end_section "every workflow with rows jobs has its one gate, always run, needing every other job"

# ── 9. a workflow that calls run-classes states its schedules ─────────
begin "a workflow that calls run-classes has exactly one weekly and one monthly schedule, and no other"
for f in ${wf_files[@]+"${wf_files[@]}"}; do
  calls=$(yq -r '(.jobs // {}) | [.[].steps[]?.uses, .[].uses] | .[] | select(. != null)' "$f" 2>/dev/null) || calls=""
  grep -q 'actions/run-classes' <<<"$calls" || continue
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
    finding "$f" "$(line_of "$f" 1 "schedule:")" "a workflow that calls run-classes has $total schedule crons, $weekly weekly and $monthly monthly; it needs exactly one weekly and one monthly, and no other"
  fi
done
end_section "every workflow that calls run-classes has one weekly and one monthly schedule"

echo ""
if [ "$status" -eq 0 ]; then
  echo "Workflow rules passed."
else
  echo "Workflow rules FAILED." >&2
fi
exit "$status"
