#!/usr/bin/env bash
# Proves tool/lint_shell.sh offline, its fetch rule: a curl command that sets no
# --max-time is a finding at its line, a continued command counts the flags on
# every line it joins, and a word that names curl without running it is no
# finding. Run by `make test-tools`.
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

echo "lint_shell_test: all cases pass"
