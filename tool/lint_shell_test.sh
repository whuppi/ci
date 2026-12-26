#!/usr/bin/env bash
# Proves tool/lint_shell.sh offline, two of its rules. The fetch rule: a curl
# command that sets no --max-time is a finding at its line, a continued command
# counts the flags on every line it joins, and a word that names curl without
# running it is no finding. The early-success rule: a script that passes and the
# same script with one thing changed that fails, for each form it judges. Also
# that a missing shellcheck or yq fails the lint. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
lint="$here/lint_shell.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# lint <dir>: runs the shell lint in the repository <dir>; its output is in $out.
# The other sections may find things in a scratch repository, so only the fetch
# section is read.
lint() { out=$(cd "$1" && bash "$lint" 2>&1) || true; }

# curl_section <output>: the fetch rule's section of a lint run.
curl_section() {
  awk '/^── every curl fetch/ { on = 1; next } /^(── |Shell lint)/ { on = 0 } on' <<<"$1"
}

# flagged <section> <text> <message>: the section prints the text.
flagged() { grep -qF -- "$2" <<<"$1" || fail "$3: '$2' not printed: $1"; }

# --- a repository with a finding in each way the rule can be broken ----------

mixed="$work/mixed"
mkdir -p "$mixed"
git -C "$mixed" init -q
cat > "$mixed/bad.sh" <<'EOF'
#!/usr/bin/env bash
u=x
curl -fsSL "$u" -o out
x=$(curl -s "$u")
echo "$x"
EOF
cat > "$mixed/cont.sh" <<'EOF'
#!/usr/bin/env bash
u=x
z=$(curl -fsSL \
  "$u")
echo "$z"
EOF
cat > "$mixed/good.sh" <<'EOF'
#!/usr/bin/env bash
u=x
curl -fsSL --max-time 5 "$u" -o out
y=$(curl -fsSL \
  --max-time 5 "$u")
echo "$y"
apt-get install -y make curl ca-certificates
echo "curl is named in a string"
# curl -s without a limit is only a comment
EOF

lint "$mixed"
sec=$(curl_section "$out")
flagged "$sec" "bad.sh:3: curl -fsSL" "fetch: a curl with no --max-time is a finding at its line"
flagged "$sec" "bad.sh:4: x=" "fetch: a curl inside a substitution with no --max-time is a finding"
flagged "$sec" "cont.sh:3: z=" "fetch: a continued curl with no --max-time is a finding at its first line"
ok "fetch: a curl with no --max-time is a finding, plain, in a substitution and continued"

if grep -qF -- "good.sh:" <<<"$sec"; then
  fail "fetch: a curl with --max-time, a word that names curl or a comment is a finding: $sec"
fi
ok "fetch: a curl with --max-time, a continued one with it on its second line, a package name, a string and a comment are no finding"

# --- a repository with only the passing forms --------------------------------

clean="$work/clean"
mkdir -p "$clean"
git -C "$clean" init -q
cp "$mixed/good.sh" "$clean/good.sh"
lint "$clean"
flagged "$(curl_section "$out")" "clean — every curl command sets --max-time" "fetch: a repository with only the passing forms is clean"
ok "fetch: the section reads clean when every curl command sets --max-time"

# --- the early-success rule: each form, then one thing changed ----------------

# The rule's section of a lint run.
early_section() {
  awk '/^── every early success/ { on = 1; next } /^(── |Shell lint)/ { on = 0 } on' <<<"$1"
}

early="$work/early"
mkdir -p "$early"
git -C "$early" init -q

# passes_and_fails <name> <line the finding names> <passing script> <failing script>
passes_and_fails() {
  local name="$1" line="$2" good="$3" bad="$4" sec
  printf '#!/usr/bin/env bash\n%s\n' "$good" >"$early/case.sh"
  lint "$early"
  sec=$(early_section "$out")
  grep -qF -- "clean — every early success says why it passes" <<<"$sec" ||
    fail "early success, $name: the passing script is a finding: $sec"
  printf '#!/usr/bin/env bash\n%s\n' "$bad" >"$early/case.sh"
  lint "$early"
  sec=$(early_section "$out")
  flagged "$sec" "case.sh:$line:" "early success, $name: the changed script is no finding"
  ok "early success, $name"
}

passes_and_fails "an early exit 0 needs a reason" 2 \
  $'[ -f x ] || exit 0  # passes: nothing to do without x\necho done' \
  $'[ -f x ] || exit 0\necho done'
passes_and_fails "an empty reason is none" 2 \
  $'[ -f x ] || exit 0  # passes: r\necho done' \
  $'[ -f x ] || exit 0  # passes:\necho done'
passes_and_fails "a script's last statement is not early under set -e" 4 \
  $'set -e\necho x\nexit 0' \
  $'set -e\necho x\nexit 0\necho y'
passes_and_fails "without set -e the last statement needs its reason" 3 \
  $'echo x\nexit 0  # passes: it only prints' \
  $'echo x\nexit 0'
passes_and_fails "a function's last statement is not early under set -e" 5 \
  $'set -e\nf() {\n  echo x\n  return 0\n}' \
  $'set -e\nf() {\n  echo x\n  return 0\n  echo y\n}'
passes_and_fails "a final line after || on the line before is not final" 5 \
  $'set -e\nf() {\n  [ -f y ] || false\n  return 0\n}' \
  $'set -e\nf() {\n  [ -f y ] ||\n  return 0\n}'
passes_and_fails "then at the start of a line" 3 \
  $'if [ -f x ]\nthen false\nfi' \
  $'if [ -f x ]\nthen exit 0\nfi\necho'
passes_and_fails "a bare exit after a command that succeeded" 2 \
  $'[ -f x ] || exit\necho' \
  $'{ echo skipping; exit; }\necho'
passes_and_fails "a bare return after &&" 3 \
  $'f() {\n  [ -z "$x" ] || return\n}' \
  $'f() {\n  [ -z "$x" ] && return\n  echo y\n}'
passes_and_fails "a variable or a quoted status is a success nothing states" 2 \
  $'[ -f x ] || exit 1\necho' \
  $'[ -f x ] && exit "$rc"\necho'
passes_and_fails "a quoted 0 is a 0" 2 \
  $'[ -f x ] || exit "$?"  # passes: the status of the look\necho' \
  $'[ -f x ] && exit "0"\necho'
passes_and_fails "a status of the last command" 2 \
  $'echo x || exit $?\necho' \
  $'[ -f x ] && exit $?\necho'
passes_and_fails "|| : of a file look" 2 \
  $'[ -f x ] || false\necho' \
  $'[ -f x ] || :\necho'
passes_and_fails "|| break of a file look" 3 \
  $'for f in *; do\n  [ -f "$f" ] || false\ndone' \
  $'for f in *; do\n  [ -f "$f" ] || break\ndone'
passes_and_fails "&& continue of a file look" 3 \
  $'for f in *; do\n  [ -f "$f" ] && echo "$f"\ndone' \
  $'for f in *; do\n  [ -f "$f" ] && continue\ndone'
passes_and_fails "a shift is no here-document" 4 \
  $'n=$((1 << k))\necho\necho' \
  $'n=$((1 << k))\necho\n[ -f x ] || exit 0\necho done'
passes_and_fails "a delimiter with a dash ends its document" 6 \
  $'cat >s <<\'END-1\'\nexit 0\nEND-1\necho' \
  $'cat >s <<\'END-1\'\nx\nEND-1\necho\nexit 0\necho'
passes_and_fails "a quoted delimiter with a space" 5 \
  $'cat >s <<"EOF 2"\nexit 0\nEOF 2' \
  $'cat >s <<"EOF 2"\nEOF 2\necho\nexit 0\necho'

# --- the run: blocks of a workflow are read --------------------------------------

mkdir -p "$early/.github/workflows"
printf 'on: push\njobs:\n  a:\n    runs-on: ubuntu-24.04\n    steps:\n      - shell: bash\n        run: |\n          [ -f x ] || exit 0\n          echo y\n' > "$early/.github/workflows/w.yml"
printf '#!/usr/bin/env bash\necho ok\n' > "$early/case.sh"
lint "$early"
sec=$(early_section "$out")
flagged "$sec" ".github/workflows/w.yml:8:" "early success in a workflow run: block"
ok "an early success in a workflow's run: block is a finding"
rm "$early/.github/workflows/w.yml"

# --- the scanner's failure is a failure -------------------------------------------

mkdir -p "$work/badawk"
real_awk=$(command -v awk) || fail "awk is not installed"
printf '#!/usr/bin/env bash\ncase "$1" in *"function push"*) exit 2 ;; esac\nexec %q "$@"\n' "$real_awk" > "$work/badawk/awk"
chmod +x "$work/badawk/awk"
status=0
out=$(cd "$early" && PATH="$work/badawk:$PATH" bash "$lint" 2>&1) || status=$?
[ "$status" = 1 ] || fail "a failing scanner: exit $status, want 1: $out"
grep -qF "the scan of the early successes failed" <<<"$out" || fail "the failed scan is not named: $out"
ok "a scanner that fails, fails the lint and judges nothing as clean"
passes_and_fails "the closing brace of a group is not a function's" 5 \
  $'f() {\n  a || {\n    echo x\n    return 1\n  }\n}' \
  $'f() {\n  a || {\n    echo x\n    return 0\n  }\n}'
passes_and_fails "a return 0 after && is early even before the closing brace" 4 \
  $'f() {\n  echo x\n  a && return 1\n}' \
  $'f() {\n  echo x\n  a && return 0\n}'
passes_and_fails "a one-line function's last statement is not early under set -e" 3 \
  $'set -e\nf() { echo x; return 0; }' \
  $'set -e\nf() { echo x; return 0; echo y; }'
passes_and_fails "|| continue of a file test" 3 \
  $'for f in *; do\n  [ -f "$f" ] || continue  # passes: an unmatched glob\ndone' \
  $'for f in *; do\n  [ -f "$f" ] || continue\ndone'
passes_and_fails "|| continue of a string test is no look" 3 \
  $'for f in *; do\n  [ -n "$f" ] || continue\ndone' \
  $'for f in *; do\n  [ -d "$f" ] || continue\ndone'
passes_and_fails "|| true of a tool look" 2 \
  $'command -v jq  # || true in a comment\necho "$(cat x || true)"' \
  'bin=$(command -v jq || true)'
passes_and_fails "|| true of a tag look" 2 \
  'tags=$(git tag -l)' \
  'tags=$(git tag -l || true)'
passes_and_fails "a trap's quoted text runs" 2 \
  "trap 'rm -f x' EXIT" \
  "trap 'rm -f x; exit 0' TERM"
passes_and_fails "a here-document's text is not code" 4 \
  $'cat >s <<\'EOF2\'\nexit 0\necho\nEOF2' \
  $'cat >s <<\'EOF2\'\nEOF2\nexit 0\necho'
passes_and_fails "an escaped quote does not end an ANSI-C string" 2 \
  "x=\$'it\\'s; exit 0 here'; echo x" \
  "x=\$'it\\'s'; exit 0; echo y"
passes_and_fails "a quoted string is not code" 2 \
  'echo "; exit 0"; echo x' \
  'echo x; exit 0; echo y'

# --- a missing tool is a failure -------------------------------------------------

# A PATH with the lint's own programs but no shellcheck and no yq.
mkdir -p "$work/path"
for p in bash git grep sed awk printf cat dirname basename rm; do
  found=$(command -v "$p") || fail "$p is not installed"
  ln -sf "$found" "$work/path/$p"
done
status=0
out=$(cd "$clean" && PATH="$work/path" bash "$lint" 2>&1) || status=$?
[ "$status" = 1 ] || fail "a missing shellcheck and yq: exit $status, want 1: $out"
grep -qF "cannot run: 'shellcheck' is not installed" <<<"$out" || fail "shellcheck not named: $out"
grep -qF "cannot run: 'yq' is not installed" <<<"$out" || fail "yq not named: $out"
ok "a missing shellcheck or yq fails the lint and names it"

# A yq that cannot read the file fails the lint: the Python wrapper of the same
# name rejects mikefarah's expression.
mkdir -p "$work/badyq"
printf '#!/usr/bin/env bash\nexit 2\n' > "$work/badyq/yq"
chmod +x "$work/badyq/yq"
status=0
out=$(cd "$early" && mkdir -p .github/workflows && printf 'on: push\njobs:\n  a:\n    runs-on: x\n    steps:\n      - shell: pwsh\n        run: echo\n' > .github/workflows/w.yml && PATH="$work/badyq:$PATH" bash "$lint" 2>&1) || status=$?
[ "$status" = 1 ] || fail "a failing yq: exit $status, want 1: $out"
grep -qF "yq cannot read it" <<<"$out" || fail "the failing yq is not named: $out"
ok "a yq that fails, fails the lint and names it"

echo "lint_shell_test: all cases pass"
