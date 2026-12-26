#!/usr/bin/env bash
# shellcheck shell=bash
# A package runs it through tool/ci_tool.sh at the release its workflows pin
# (docs/ARCHITECTURE.md). Edit it here, in whuppi/ci: a package holds no copy of it.
#
# Shell portability + correctness gate — the "zizmor for shell". It lints the
# git repo at the CURRENT directory, so it runs both ways: `make check` in
# whuppi/ci (linting itself) and the reusable pr-checks workflow (cd'd into the
# repository checkout, linting the repository). Nine checks:
#   1. shellcheck     — correctness, quoting, broad portability.
#   2. bash 4.0+ scan — catches macOS-bash-3.2 breaks. macOS is frozen on bash
#        3.2, so a bash 4.0+ feature under `shell: bash` there is a fatal "bad
#        substitution". shellcheck's bash mode treats them as valid and
#        actionlint lints run: blocks in bash mode, so neither catches them —
#        this scan does, in scripts AND run: blocks. Keep it — shellcheck does
#        not replace it.
#   3. workflow shell — every workflow run step resolves to bash (its own
#        shell: or the workflow's defaults.run.shell), so a step can't land on
#        a Windows runner's pwsh default and break on bash syntax.
#   4. coreutils scan — GNU-only flags that break on macOS's BSD userland
#        (in-place sed, perl-regex grep, and friends). A curated blocklist,
#        not exhaustive: no static tool covers all of coreutils, so the macOS
#        CI leg (real BSD) stays the backstop. Add gotchas here as they bite.
#   5. versions.env single-writer — only set_kv may write the sourced pin file.
#   6. no inline lint suppressions — a finding is fixed at its cause, never
#        silenced next to the line. The check rejects the inline markers of
#        every linter a repository runs (shellcheck's per-line disable, zizmor's
#        per-line ignore, actionlint's disable comment, the Dart analyzer's
#        ignore and ignore-for-file comments, Python's noqa and type-ignore
#        comments) in every tracked file except Markdown, which names them
#        in prose. Tool-level policy declared once in a reviewed config file
#        (zizmor.yml's per-rule ignore for a structurally required trigger)
#        is not an inline suppression and is out of this check's scope.
#   7. pipes read to the end — under pipefail, a reader that quits early (the
#        first-lines command, a quiet or max-count grep, a sed quit) closes
#        the pipe while the writer may still be writing; the writer dies of
#        SIGPIPE, the pipeline returns 141, and the step fails or an `if`
#        reads false. It is a race: a writer that finishes in one write
#        passes, one that writes line by line (ps, adb) or more than the
#        pipe's buffer fails at random. A printf or echo of a variable is no
#        exception: a variable that held a 34 KB document failed one run in
#        ten. So a pipe feeds a reader that reads to the end: `sed -n 1p` for
#        the first line, a plain grep sent to /dev/null for a match test, or
#        no pipe at all (a here-string).
#   8. a fetch has a total limit — a curl command that sets no --max-time can
#        hang on a stalled transfer until the job's own limit ends the step.
#        A continued command (a trailing backslash) is read as one line.
#   9. an early success says why it passes — a `# passes: <reason>` comment on
#        each early success and on each `|| continue` or `|| true` of a test for
#        a file, folder, tool or tag (docs/ARCHITECTURE.md, "A check never
#        passes by skipping").
#
# A check whose own tool is missing (shellcheck, yq) fails and names it.
#
# The scans of 2 and 4 are plain grep: never paste a flagged construct verbatim into a
# comment (grep can't tell code from comment) — name it, as this header does.
set -uo pipefail

# Self-contained: no lib.sh source (this gate uses none of its helpers), so it
# runs through tool/ci_tool.sh in any package without dragging a lib.sh along.
# Lints the git repo at the CURRENT directory — cd into the repo to lint first.
git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "lint_shell: run inside a git repo" >&2; exit 2; }

status=0

# A check whose tool is missing cannot run, so the lint fails and names it; it
# never passes by skipping. The other checks still run.
missing_tool() {  # tool  install-hint
  echo "  cannot run: '$1' is not installed ($2)" >&2
  status=1
}

# What the scans inspect: the shell scripts and the .github YAML (workflow and
# composite-action run: blocks) that git lists, tracked or new and not ignored.
# A new script is linted before it is added, so a local run and CI see the same
# files. git's own list, not a directory walk, keeps an ignored vendor/ or
# generated/ folder out with no path excludes to maintain. If a tracked
# vendored tree ever needs skipping, add a `:!path` pathspec to the calls below.
sh_files=()
while IFS= read -r f; do sh_files+=("$f"); done < <(git ls-files -co --exclude-standard '*.sh')

# /dev/null sentinel: keeps the array non-empty so it expands safely under
# `set -u` on bash 3.2, and grep never falls through to reading stdin.
scan_files=(/dev/null)
[ "${#sh_files[@]}" -gt 0 ] && scan_files+=("${sh_files[@]}")
while IFS= read -r f; do scan_files+=("$f"); done < <(git ls-files -co --exclude-standard '.github' | grep -E '\.ya?ml$')

# ── 1. shellcheck every tracked shell script ─────────────────────────
# -x follows sourced files; warning severity (notes stay advisory).
echo "── shellcheck (tracked *.sh) ──"
if ! command -v shellcheck >/dev/null 2>&1; then
  missing_tool shellcheck "brew install shellcheck / apt-get install shellcheck"
elif [ "${#sh_files[@]}" -gt 0 ]; then
  if shellcheck -x -S warning "${sh_files[@]}"; then
    echo "  clean"
  else
    status=1
  fi
fi

# ── 2. bash 4.0+ feature scan (scripts + .github run: blocks) ─────────
echo "── bash 4.0+ portability scan (tracked shell + .github YAML) ──"
hits=0
scan() {  # ERE  human-description
  local found
  found=$(grep -nE "$1" "${scan_files[@]}" 2>/dev/null || true)
  if [ -n "$found" ]; then
    echo "  bash 4.0+ feature — $2:" >&2
    printf '%s\n' "$found" | sed 's/^/    /' >&2
    hits=1
  fi
}
# Each ERE matches ONLY a 4.0+ construct, never a 3.2-safe bashism.
scan '\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?(\^|,)'             'case modification (caret/comma)'
scan '\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?@[a-zA-Z]'         'parameter transform (at-letter)'
scan '(^|[^[:alnum:]_])(declare|local|typeset|readonly)[[:space:]]+-[a-zA-Z]*A' 'associative array'
scan '(^|[^[:alnum:]_])(mapfile|readarray)([[:space:]]|$)'     'mapfile/readarray'
scan '(^|[^[:alnum:]_])coproc([[:space:]]|$)'                  'coproc'
scan '&>{2}'                                                   'append-both redirect'
if [ "$hits" -eq 0 ]; then
  echo "  clean — bash 3.2 compatible"
else
  status=1
fi

# ── 3. every workflow run step resolves to bash (Windows safety) ──────
# A run step with bash syntax that lands on a Windows runner (default shell
# pwsh) breaks. Each run step must be bash, via its own shell: or the
# workflow's defaults.run.shell. yq reads the effective shell properly.
echo "── workflow run steps are bash (Windows safety) ──"
if ! command -v yq >/dev/null 2>&1; then
  missing_tool yq "brew install yq / snap install yq (mikefarah Go build) / choco install yq"
else
  nonbash=0
  for wf in .github/workflows/*.yml; do
    [ -e "$wf" ] || continue  # passes: a repository with no workflows has no run step
    if ! bad=$(yq '(.defaults.run.shell // "") as $d | .jobs[] | select(.steps) | .steps[] | select(has("run")) | select((.shell // $d) != "bash") | (.name // .id // "unnamed")' "$wf" 2>&1); then
      echo "  ${wf#./} — yq cannot read it (mikefarah's yq is needed, not the Python wrapper of the same name):" >&2
      printf '%s\n' "$bad" | sed 's/^/    /' >&2
      nonbash=1
      continue
    fi
    if [ -n "$bad" ]; then
      echo "  ${wf#./} — run step(s) not on bash (set shell: bash or defaults.run.shell):" >&2
      printf '%s\n' "$bad" | sed 's/^/    /' >&2
      nonbash=1
    fi
  done
  if [ "$nonbash" -eq 0 ]; then
    echo "  clean — every workflow run step is bash"
  else
    status=1
  fi
fi

# ── 4. GNU-only coreutils flags (break on macOS's BSD userland) ───────
# Curated blocklist. Descriptions name each flag in prose, never as the
# literal command-and-flag, so the scan can't match its own text.
echo "── BSD/GNU coreutils portability (tracked shell + .github YAML) ──"
gnuism=0
gscan() {  # ERE  human-description
  local found
  found=$(grep -nE "$1" "${scan_files[@]}" 2>/dev/null || true)
  if [ -n "$found" ]; then
    echo "  GNU-only — $2:" >&2
    printf '%s\n' "$found" | sed 's/^/    /' >&2
    gnuism=1
  fi
}
# These patterns use the portable (^|[^[:alnum:]_]) boundary idiom, never the
# backslash-b form: a GNU / modern-BSD grep extension that matches nothing on an
# old BSD grep (the userland this check protects). A gscan rule here flags any
# grep/sed reaching for the non-portable boundary forms — this file included.
gscan '(^|[^[:alnum:]_])sed +(-[a-zA-Z]+ )*-i([[:space:]]|$)' 'in-place sed with no suffix (BSD needs one; use a .bak suffix or a tmpfile)'
gscan '(^|[^[:alnum:]_])sed +-[a-zA-Z]*r([[:space:]]|$)' 'sed extended-regex via the GNU flag (use the portable E flag)'
gscan '(^|[^[:alnum:]_])grep([[:space:]][^|;&]*)? -[a-zA-Z]*P([[:space:]]|$)' 'grep perl-regex flag'
gscan '(^|[^[:alnum:]_])readlink +-[a-zA-Z]*f' 'readlink follow flag (absent on macOS; use a realpath helper)'
gscan '(^|[^[:alnum:]_])date +(-d([^[:alnum:]_]|$)|--date)' 'date relative flag (BSD uses the v flag)'
gscan '(^|[^[:alnum:]_])stat +(-c([^[:alnum:]_]|$)|--format|--printf)' 'stat format flag (BSD uses the f flag)'
gscan '(^|[^[:alnum:]_])find[[:space:]][^|;&]*-printf' 'find print-format action'
gscan '(^|[^[:alnum:]_])xargs +(-d([^[:alnum:]_]|$)|--delimiter)' 'xargs delimiter flag'
gscan '(^|[^[:alnum:]_])cp[[:space:]][^|;&]*--parents' 'cp parents flag'
gscan '(^|[^[:alnum:]_./-])(tac|nproc|sponge)([[:space:]]|$)' 'GNU-only command (no BSD tool by that name)'
gscan '(^|[^[:alnum:]_])sort +-[a-zA-Z]*V' 'sort version-sort flag (older BSD sort lacks it)'
gscan '(^|[^[:alnum:]_])grep[[:space:]].*\\\|' 'grep BRE alternation via backslash-pipe (switch to -E with a plain pipe)'
gscan '(^|[^[:alnum:]_])sed[[:space:]].*\\\|' 'sed BRE alternation via backslash-pipe (switch to -E with a plain pipe)'
gscan '(^|[^[:alnum:]_])(sha256sum|sha512sum|sha1sum|md5sum|shasum)[[:space:]][^|<]*["$][^|]*\|[[:space:]]*(awk|cut|head)' 'checksum of a path argument piped to field extraction — coreutils escapes the digest line on a backslash/Windows path; feed the file on stdin'
gscan '(^|[^[:alnum:]_])(grep|sed)[[:space:]][^|;&]*(\\[b<>]|\[\[:[<>]:\]\])' 'non-portable word boundary in a grep/sed regex — backslash-b and backslash-angle break on old BSD grep, the bracket-colon-angle forms break on GNU; use the portable (^|[^[:alnum:]_]) class'
if [ "$gnuism" -eq 0 ]; then
  echo "  clean — portable across BSD + GNU"
else
  status=1
fi

# ── 5. versions.env single-writer (set_kv only) ──────────────────────
# versions.env is sourced (executed), so every write must pass set_kv's shape
# gate. set_kv writes through a temp file and a rename, never a literal redirect
# into the file, so a second writer (a redirect, a tee, or an in-place stream
# edit that names versions.env) would slip an unvalidated value into a sourced
# file. Flag any such writer. (Constructs are named in prose, not pasted, so
# this rule doesn't match itself.)
echo "── versions.env single-writer (set_kv only) ──"
vw_files=(/dev/null)
while IFS= read -r f; do vw_files+=("$f"); done < <(git ls-files -co --exclude-standard '*.sh'; git ls-files -co --exclude-standard '.github' | grep -E '\.ya?ml$')
vw=$(grep -nE '(>>?[[:space:]]*"?[^"[:space:]]*versions\.env|(^|[^[:alnum:]_])tee[[:space:]][^|]*versions\.env|(^|[^[:alnum:]_])sed[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*-i[^|]*versions\.env)' "${vw_files[@]}" 2>/dev/null || true)
if [ -z "$vw" ]; then
  echo "  clean — only set_kv writes versions.env"
else
  echo "  versions.env written outside set_kv (sourced file; an unvalidated write executes):" >&2
  printf '%s\n' "$vw" | sed 's/^/    /' >&2
  status=1
fi

# ── 6. no inline lint suppressions ──────────────────────────────────
# Markers are matched with a quantifier between their words, so this file's
# own pattern text never matches itself (the header names them in prose).
echo "── no inline lint suppressions (tracked files, Markdown excepted) ──"
sup_files=(/dev/null)
while IFS= read -r f; do
  case "$f" in *.md|*.MD|tool/lint_shell.sh) continue ;; esac
  sup_files+=("$f")
done < <(git ls-files -co --exclude-standard)
sup=$(grep -nE '(shellcheck[[:space:]]+disable=|zizmor:[[:space:]]+ignore\[|actionlint-[d]isable|//[[:space:]]+ignore(_for_file)?:|#[[:space:]]+noqa([[:space:]:]|$)|#[[:space:]]+type:[[:space:]]+ignore|#[[:space:]]+pylint:[[:space:]]+disable|#[[:space:]]+nosec|eslint-[d]isable)' "${sup_files[@]}" 2>/dev/null || true)
if [ -z "$sup" ]; then
  echo "  clean — no linter is silenced inline"
else
  echo "  inline suppression — fix the finding at its cause (a structurally required exception belongs in the tool's config file, with its reason):" >&2
  printf '%s\n' "$sup" | sed 's/^/    /' >&2
  status=1
fi

# ── 7. pipes read to the end (SIGPIPE under pipefail) ───────────────
# The pattern names the readers with a bracket inside the word, so this file
# never matches itself.
echo "── pipes read to the end (tracked shell and YAML) ──"
pipe_files=(/dev/null)
while IFS= read -r f; do pipe_files+=("$f"); done < <(git ls-files -co --exclude-standard '*.sh' '*.yml' '*.yaml')
early=$(grep -nE '[|][[:space:]]*(he[a]d([[:space:]]|$)|sed[[:space:]]+-?[0-9]*q|grep[[:space:]]+(-[a-zA-Z]*[qm][a-zA-Z]*|--quiet|--max-count))' "${pipe_files[@]}" 2>/dev/null || true)
if [ -z "$early" ]; then
  echo "  clean — every pipe reader reads to the end"
else
  echo "  early-exit reader after a pipe (SIGPIPE under pipefail; use sed -n 1p, a plain grep to /dev/null, or a here-string):" >&2
  printf '%s\n' "$early" | sed 's/^/    /' >&2
  status=1
fi

# ── 8. a fetch has a total limit (--max-time) ─────────────────────────
# Each curl command is read as one logical line: a line ending in a backslash
# joins the next, so a flag on a continued line counts. A command is a curl
# at the start of a command, after a separator, or inside a substitution, so
# a word that names curl as an argument or in a string is not one.
echo "── every curl fetch sets a total limit (--max-time) ──"
fetch_files=(/dev/null)
while IFS= read -r f; do
  # This file and its test hold the commands the rule looks for, as text.
  case "$f" in tool/lint_shell.sh | tool/lint_shell_test.sh) continue ;; esac
  fetch_files+=("$f")
done < <(git ls-files -co --exclude-standard '*.sh')
nomax=$(awk '
  FNR == 1 { pending = 0 }
  {
    if (!pending) { start = FNR; joined = ""; pending = 1 }
    cont = ($0 ~ /\\[ \t]*$/)
    line = $0
    sub(/\\[ \t]*$/, "", line)
    joined = joined " " line
    if (cont) next
    pending = 0
    if (joined ~ /^[ \t]*#/) next
    if (joined ~ /(^[ \t]*|[;&|({!][ \t]*|[ \t](then|do|else|exec)[ \t]+)curl[ \t]/ && joined !~ /--max-time/) print FILENAME ":" start ": " substr(joined, 2)
  }
' "${fetch_files[@]}")
if [ -z "$nomax" ]; then
  echo "  clean — every curl command sets --max-time"
else
  echo "  a curl fetch with no total limit (a stalled transfer hangs the step; set --max-time to the time the fetch needs):" >&2
  printf '%s\n' "$nomax" | sed 's/^/    /' >&2
  status=1
fi

# ── 9. every early success says why it passes ────────────────────────
# A check that cannot find what it needs fails and names what is missing
# (docs/ARCHITECTURE.md). No lint can know what a script needs, so this one
# makes every early success a reviewed line that carries its reason: an early
# `exit 0` or `return 0`, and a `|| continue` or `|| true` on a line that looks
# for a file, a folder, a tool or a git tag. The marker is a comment on the same
# line, `# passes: <reason>`. A script's last statement and a function's last
# statement are not early. Text in quotes and in here-documents is not code,
# except on a trap line, whose quoted text runs.
echo "── every early success carries a reason (# passes:) ──"
early_scan='
  function push(s) { stack[++sp] = s }
  function pop() { if (sp > 0) sp-- }
  function top() { return sp > 0 ? stack[sp] : "c" }
  # The code of one line: strings, comments and here-document bodies removed.
  function strip(line,    out, i, n, c, s, rest, d, w, trapline) {
    out = ""; comment = ""; n = length(line); i = 1
    trapline = (sp == 0 && line ~ /^[ \t]*trap[ \t]/)
    while (i <= n) {
      c = substr(line, i, 1); s = top()
      if (s == "s") { if (c == "\047") { pop(); if (trapline) out = out ";" } else if (trapline) out = out c; i++; continue }
      if (s == "a") { if (c == "\\") { i += 2; continue }; if (c == "\047") pop(); i++; continue }
      if (s == "d") {
        if (c == "\\") { i += 2; continue }
        if (c == "\"") { pop(); out = out "\""; i++; continue }
        if (substr(line, i, 2) == "$(") { push("p"); out = out "$("; i += 2; continue }
        if (trapline) out = out c
        i++; continue
      }
      if (c == "\\") { out = out substr(line, i, 2); i += 2; continue }
      if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;&|(]/)) { comment = substr(line, i); break }
      if (substr(line, i, 2) == "$\047") { push("a"); out = out "\047"; i += 2; continue }
      if (c == "\047") { push("s"); out = out (trapline ? ";" : "\047"); i++; continue }
      if (c == "\"") { push("d"); out = out "\""; i++; continue }
      if (substr(line, i, 2) == "$(") { push("p"); out = out "$("; i += 2; continue }
      if (s == "p" && c == "(") push("p")
      else if (s == "p" && c == ")") pop()
      if (substr(line, i, 2) == "<<" && substr(line, i + 2, 1) != "<" && substr(line, i - 1, 1) != "<") {
        rest = substr(line, i + 2); d = 0
        if (substr(rest, 1, 1) == "-") { d = 1; rest = substr(rest, 2) }
        sub(/^[ \t]*/, "", rest)
        w = ""
        if (arithmetic(out)) w = ""
        else if (substr(rest, 1, 1) == "\047" && match(substr(rest, 2), /^[^\047]+\047/)) w = substr(rest, 2, RLENGTH - 1)
        else if (substr(rest, 1, 1) == "\"" && match(substr(rest, 2), /^[^"]+"/)) w = substr(rest, 2, RLENGTH - 1)
        else if (match(rest, /^\\?[A-Za-z_][^ \t;|&<>()"\047]*/)) { w = substr(rest, 1, RLENGTH); gsub(/\\/, "", w) }
        if (w != "") { nh++; hword[nh] = w; hdash[nh] = d }
      }
      out = out c; i++
    }
    return out
  }
  # Whether the code so far ends inside (( )), where << is a shift.
  function arithmetic(so_far,    a, b, t) {
    t = so_far; a = gsub(/\(\(/, "", t); t = so_far; b = gsub(/\)\)/, "", t)
    return a > b
  }
  function next_code(i,    j) { for (j = i + 1; j <= count; j++) if (code[j] ~ /[^ \t]/) return j; return 0 }
  # Whether the closing brace that starts line j closes a function body.
  function closes_function(j,    k, depth, fn, m, x) {
    depth = 0
    for (k = 1; k <= j; k++) {
      m = code[k]
      while (match(m, /(^|[ \t;)|&])[{}]($|[ \t;)|&])/)) {
        x = substr(m, RSTART, RLENGTH)
        if (x ~ /[{]/) {
          depth++
          fn[depth] = (code[k] ~ /[A-Za-z0-9_][ \t]*\(\)[ \t]*[{]|^[ \t]*function[ \t]/ || (k > 1 && code[k - 1] ~ /[A-Za-z0-9_][ \t]*\(\)[ \t]*$/))
        } else {
          if (k == j) return fn[depth]
          if (depth > 0) depth--
        }
        m = substr(m, RSTART + (RLENGTH > 1 ? RLENGTH - 1 : 1))
      }
    }
    return 0
  }
  function report(i, what) {
    if (note[i] ~ /#[ \t]*passes:[ \t]*[^ \t]/) return
    print file ":" i ": " what ": " raw[i]
  }
  # Whether the early success at code[i] is the last statement of its script
  # or of its function, with nothing but `;` before it on the line.
  # The code before line i ends in an operator that makes line i conditional.
  function conditional(i,    k) {
    for (k = i - 1; k >= 1; k--) if (code[k] ~ /[^ \t]/) return code[k] ~ /([|][|]|&&|[|])[ \t]*$/
    return 0
  }
  # A final statement is exempt only in a script that stops at the first
  # failure, so that reaching the line says that everything above passed.
  function is_last(i,    j) {
    if (!errexit || conditional(i)) return 0
    if (code[i] !~ /(^|;)[ \t]*(exit|return)([ \t]+(0|""|"?[$][^ \t;}]*"?))?[ \t]*;?([ \t]*[}])?[ \t]*$/) return 0
    if (code[i] ~ /(&&|[|][|])[ \t]*(exit|return)([ \t]|;|$)/) return 0
    if (code[i] ~ /[}][ \t]*$/)
      return code[i] ~ /return([ \t]+[^;]*)?;[ \t]*[}]/ && code[i] ~ /^[ \t]*[A-Za-z0-9_]+[ \t]*\(\)[ \t]*[{]/
    j = next_code(i)
    if (code[i] ~ /exit([ \t]+[^ \t;]+)?[ \t]*;?[ \t]*$/) return j == 0
    return j > 0 && code[j] ~ /^[ \t]*[}]/ && closes_function(j)
  }
  function judge(    i, m, p) {
    errexit = 0
    for (i = 1; i <= count; i++)
      if (code[i] ~ /(^|[;&|({][ \t]*)set[ \t]+(-[A-Za-z]*e|-o[ \t]+errexit)/ || code[i] ~ /(^|[;&|({][ \t]*)set[ \t]+(-[A-Za-z]+[ \t]+)*-[A-Za-z]*e/) errexit = 1
    if (file ~ /\.ya?ml$/) errexit = 1
    for (i = 1; i <= count; i++) {
      m = code[i]
      if (m ~ /(^[ \t]*((then|do|else)[ \t]+)?|[;&|({)!][ \t]*|[ \t](then|do|else)[ \t]+)(exit|return)[ \t]+0([ \t]*($|[;)}&|]))/ && !is_last(i))
        report(i, "early success")
      else {
        # A status that is not a written 0: no word at all, a variable, or a
        # quoted word. After || it carries the failure on, so it is not one.
        p = m; gsub(/[|][|][ \t]*(exit|return)/, "|| failed", p)
        if (p ~ /(^[ \t]*((then|do|else)[ \t]+)?|[;&|({)!][ \t]*|[ \t](then|do|else)[ \t]+)(exit|return)([ \t]*($|[;)}&|])|[ \t]+("|\$))/ && !conditional(i))
          if (!is_last(i)) report(i, "a success nothing states")
      }
      if ((m ~ /[|][|][ \t]*(continue|true|break|:)([^[:alnum:]_]|$)/ || m ~ /&&[ \t]*continue([^[:alnum:]_]|$)/) &&
          (m ~ /\[\[?[ \t]+(![ \t]+)?-[a-hkprstuwxLNOGS][ \t]/ ||
           m ~ /(^|[^[:alnum:]_.-])test[ \t]+(![ \t]+)?-[a-hkprstuwxLNOGS][ \t]/ ||
           m ~ /command[ \t]+-v/ ||
           m ~ /(^|[;&|(!{]|[ \t](if|then|do|else|while))[ \t]*(which|type|hash)[ \t]/ ||
           m ~ /(^|[^[:alnum:]_.-])git([ \t]+-C[ \t]+[^ \t]+)?[ \t]+(rev-parse|tag|show-ref|ls-remote)([^[:alnum:]_-]|$)/))
        report(i, "a failed look passes")
    }
  }
  FNR == 1 { if (count) judge(); count = 0; sp = 0; nh = 0; file = FILENAME }
  {
    count = FNR; raw[FNR] = $0; code[FNR] = ""; note[FNR] = ""
    if (nh > 0) {
      t = $0; if (hdash[1]) sub(/^\t+/, "", t)
      if (t == hword[1]) { for (i = 1; i < nh; i++) { hword[i] = hword[i + 1]; hdash[i] = hdash[i + 1] } nh-- }
      next
    }
    code[FNR] = strip($0); note[FNR] = comment
  }
  END { if (count) judge() }
'
# A run: block of a workflow or an action is a script too (GitHub runs a bash
# step with -e), so each YAML file is read with only its run: blocks in place,
# every other line empty, which keeps the line numbers.
run_blocks='
  inblock {
    if ($0 ~ /^[ \t]*$/) { print ""; next }
    n = match($0, /[^ \t]/) - 1
    if (n > indent) { print substr($0, indent + 3); next }
    inblock = 0
  }
  /^[ \t]*(-[ \t]+)?run:[ \t]*[|>][-+]?[ \t]*$/ { indent = index($0, "run:") - 1; inblock = 1; print ""; next }
  /^[ \t]*(-[ \t]+)?run:[ \t]+[^|> \t]/ { line = $0; sub(/^[ \t]*(-[ \t]+)?run:[ \t]+/, "", line); print line; next }
  { print "" }
'
scan_dir=$(mktemp -d)
early_files=(/dev/null)
while IFS= read -r f; do
  [ -f "$f" ] || continue  # passes: a file git lists that the tree lost has nothing to judge
  early_files+=("$f")
done < <(git ls-files -co --exclude-standard '*.sh')
while IFS= read -r f; do
  [ -f "$f" ] || continue  # passes: a file git lists that the tree lost has nothing to judge
  mkdir -p "$scan_dir/$(dirname "$f")"
  awk "$run_blocks" "$f" > "$scan_dir/$f" || { echo "  cannot read the run: blocks of $f" >&2; status=1; }
  early_files+=("$scan_dir/$f")
done < <(git ls-files -co --exclude-standard '.github' 'action.yml' 'action.yaml' '*/action.yml' '*/action.yaml' | grep -E '\.ya?ml$')
scanned=0
unsaid=$(awk "$early_scan" "${early_files[@]}") || scanned=$?
unsaid=${unsaid//"$scan_dir/"/}
rm -rf "${scan_dir:?}"
if [ "$scanned" -ne 0 ]; then
  echo "  the scan of the early successes failed (awk exit $scanned): nothing was judged" >&2
  status=1
elif [ -z "$unsaid" ]; then
  echo "  clean — every early success says why it passes"
else
  echo "  an early success with no reason (remove it, so that the check fails and names what is missing, or end the line with # passes: <reason>):" >&2
  printf '%s\n' "$unsaid" | sed 's/^/    /' >&2
  status=1
fi

echo ""
if [ "$status" -eq 0 ]; then
  echo "Shell lint passed."
else
  echo "Shell lint FAILED." >&2
fi
exit "$status"  # passes: 1 when a check found something
