# shellcheck shell=bash
# The harness of the secrets tests, sourced by secrets_test.sh,
# secrets_commands_test.sh and bitwarden_test.sh: a repository with its two
# declaration files and a config, stub gh and bws programs on PATH, and the checks
# the tests use. No network and no real vault. It runs no test itself.
#   harness: $here is the folder of the calling test; sourced, never run.

set -euo pipefail
here="${here:?the calling test sets its folder}"
tool="$here/secrets.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

export HOME="$work/home" XDG_DATA_HOME="$work/data" XDG_CONFIG_HOME="$work/config"
export GH_STUB_DIR="$work/gh" GH_STUB_LOG="$work/gh.log" GH_STUB_ENVS="$work/gh-envs"
export BWS_STUB_LOG="$work/bws.log" BWS_STUB_ENV="$work/bws-env.log"
export BWS_STUB_JSON="$work/bws.json" BWS_STUB_PROJECTS="$work/bws-projects.json"
export PATH="$work/bin:$PATH"
BW_PROJECT=11111111-2222-3333-4444-555555555555
mkdir -p "$HOME" "$work/bin" "$work/gh"

# The stub gh keeps each secret as a file ENV__NAME in GH_STUB_DIR, takes the
# value on stdin, logs its arguments, and sleeps GH_STUB_SLEEP seconds if set.
cat > "$work/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_STUB_LOG"
[ -z "${GH_STUB_SLEEP:-}" ] || sleep "$GH_STUB_SLEEP"
if [ "$1" = api ]; then
  path=""
  method=GET
  for arg in "$@"; do
    case "$arg" in
      repos/*) path="$arg" ;;
      users/*) echo 7; exit 0 ;;
      PUT) method=PUT ;;
    esac
  done
  case "$path" in
    "repos/{owner}/{repo}")
      case "$*" in *"--jq .private"*) echo false ;; *) echo '{"private": false}' ;; esac
      exit 0
      ;;
    */environments\?*)
      # The live environments: each one is the file the PUT (or a test) wrote.
      cat /dev/null "$GH_STUB_ENVS"/* 2>/dev/null | jq -s '[{total_count: length, environments: .}]'
      exit 0
      ;;
  esac
  envname="${path##*/environments/}"
  if [ "$method" = PUT ]; then
    [ -z "${GH_STUB_API_FAIL:-}" ] || exit 1
    mkdir -p "$GH_STUB_ENVS"
    # GitHub makes an environment with the administrators' bypass on unless the PUT says off.
    jq --arg name "$envname" '{name: $name, can_admins_bypass: (.can_admins_bypass != false), deployment_branch_policy, protection_rules: (if .reviewers == null then []
      else [{type: "required_reviewers", prevent_self_review, reviewers: [.reviewers[] | {type: "User", reviewer: {login: "ann"}}]}] end)}' > "$GH_STUB_ENVS/$envname"
    exit 0
  fi
  if [ -n "${GH_STUB_GET_STATUS:-}" ]; then
    printf 'HTTP/2.0 %s Stub\n\n' "$GH_STUB_GET_STATUS"
    exit 1
  fi
  if [ -e "$GH_STUB_ENVS/$envname" ]; then
    printf 'HTTP/2.0 200 OK\n\n{}\n'
    exit 0
  fi
  printf 'HTTP/2.0 404 Not Found\n\n{"message":"Not Found"}\n'
  exit 1
fi
sub="$1 $2"
shift 2
env=""
name=""
while [ $# -gt 0 ]; do
  case "$1" in
    --env) env="$2"; shift 2 ;;
    --org) env="org"; shift 2 ;;
    --visibility) shift 2 ;;
    --json) shift 2 ;;
    -*) shift ;;
    *) name="$1"; shift ;;
  esac
done
case "$sub" in
  "secret set") cat > "$GH_STUB_DIR/${env}__$name" ;;
  "secret delete") rm -f "$GH_STUB_DIR/${env}__$name" ;;
  "secret list")
    first=1
    printf '['
    for f in "$GH_STUB_DIR"/"$env"__*; do
      [ -e "$f" ] || continue
      n="${f##*/}"
      n="${n#*__}"
      [ "$first" -eq 1 ] || printf ','
      first=0
      printf '{"name":"%s","updatedAt":"2026-12-01T00:00:00Z"}' "$n"
    done
    printf ']\n'
    ;;
esac
STUB

# The stub bws logs its arguments and its token environment; `project list` prints
# BWS_STUB_PROJECTS and `secret list` prints BWS_STUB_JSON.
cat > "$work/bin/bws" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$BWS_STUB_LOG"
echo "${BWS_ACCESS_TOKEN:-}" >> "$BWS_STUB_ENV"
case "$*" in
  *"project list"*) cat "$BWS_STUB_PROJECTS" ;;
  *"secret list"*) cat "$BWS_STUB_JSON" ;;
esac
STUB
chmod +x "$work/bin/gh" "$work/bin/bws"
printf '[{"id":"%s","name":"Demo"}]\n' "$BW_PROJECT" > "$BWS_STUB_PROJECTS"

repo="$work/repo"

# mkrepo: a repository named demo, with the two declaration files and a config.
mkrepo() {
  rm -rf "$repo"
  mkdir -p "$repo/.deploy"
  git -C "$repo" init -q
  git -C "$repo" remote add origin git@github.com:whuppi/demo.git
  printf 'APP_TOKEN=\nDATABASE_URL=\n' > "$repo/.env.example"
  printf '{"server":{"ip":""},"app":{"domain":""}}\n' > "$repo/.deploy/secrets.json.example"
  cfg vault=local-file store=github deploy=.deploy/secrets.json.example \
    runtime=.env.example environments="dev prod"
  mkdir -p "$repo/.github"
  printf '%s\n' 'approvals: 0' 'code_owners: false' 'dismiss_stale: false' 'environments:' \
    '  dev: { reviewers: [ann] }' '  prod: { reviewers: [ann] }' '  release: { reviewers: [ann] }' \
    '  staging: { reviewers: [ann] }' > "$repo/.github/reviews.yml"
  live_envs
}

# live_env <name>: an environment on the stub GitHub that holds what reviews.yml states.
live_env() {
  mkdir -p "$GH_STUB_ENVS"
  jq -n --arg n "$1" '{name: $n, can_admins_bypass: false, deployment_branch_policy: null, protection_rules: [{type: "required_reviewers",
    prevent_self_review: false, reviewers: [{type: "User", reviewer: {login: "ann"}}]}]}' > "$GH_STUB_ENVS/$1"
}

# cfg <lines>...: writes secrets.config.
cfg() { printf '%s\n' "$@" > "$repo/secrets.config"; }

# reset_state: empties the stores, the vault and the logs, keeping the repository.
reset_state() {
  rm -rf "$work/gh" "$work/gh-envs" "$work/data" "$work/config" "$work/bws.log" "$work/bws-env.log" "$work/gh.log"
  mkdir -p "$work/gh" "$work/data"
  : > "$work/gh.log"
  live_envs
}

# live_envs: every environment the tests use exists, as reviews.yml states it.
live_envs() {
  local name
  for name in dev prod release staging; do live_env "$name"; done
}

# run <args>: runs the tool in the repository; $out is stdout, $err is stderr, $rc the exit.
run() {
  out=""
  rc=0
  out=$(cd "$repo" && bash "$tool" "$@" 2>"$work/err") || rc=$?
  err="$(cat "$work/err")"
}

# runin <file> <args>: run with <file> on the tool's stdin.
runin() {
  local input="$1"
  shift
  out=""
  rc=0
  out=$(cd "$repo" && bash "$tool" "$@" 2>"$work/err" <"$input") || rc=$?
  err="$(cat "$work/err")"
}

# setv <env/NAME> <value>: sets one value through the tool; the value goes on stdin.
setv() {
  printf '%s' "$2" > "$work/in"
  runin "$work/in" set "$1"
}

# fill <env>: sets the four declared names of an environment.
fill() {
  for n in APP_TOKEN DATABASE_URL SERVER_IP APP_DOMAIN; do
    setv "$1/$n" "$1-$n"
  done
}

expect_fail() { [ "$rc" -ne 0 ] || fail "$1: exit 0, want a failure"; }
expect_ok() { [ "$rc" -eq 0 ] || fail "$1: exit $rc: $out $err"; }
expect_text() { case "$out$err" in *"$2"*) ;; *) fail "$1: '$2' not in: $out $err" ;; esac; }
expect_absent() { case "$out$err" in *"$2"*) fail "$1: '$2' leaked into: $out $err" ;; esac; }
