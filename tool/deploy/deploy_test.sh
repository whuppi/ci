#!/usr/bin/env bash
# Proves deploy.sh offline. Each case runs the engine on a fixture deploy folder with stub ssh, scp, docker and
# curl first on PATH; the stubs write what they were asked to a log, so no server is reached. Covers:
#   the deploy runs with host checking on, copies five files and names the domain at the end
#   a missing server.host_key refuses before any connection; a key that does not match refuses and names the host
#   a missing or empty key of the examples refuses, an empty key marked optional passes
#   deploy.config refuses an unknown key, a missing key and a value that is not a path
#   the DNS step runs the adapter with the deploy-time keys off the command line; an empty DNS= runs none
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
engine="$here/deploy.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

stubs="$work/bin"
mkdir -p "$stubs"
cat > "$stubs/ssh" <<'STUB'
#!/usr/bin/env bash
echo "ssh $*" >> "$STUB_LOG"
case "$*" in *"bash -s"*) cat > "$STUB_LOG.remote" ;; esac
if [ -e "$STUB_DIR/host_key_mismatch" ]; then echo "Host key verification failed." >&2; exit 255; fi
case "$*" in *uname*) if [ -f "$STUB_DIR/arch" ]; then cat "$STUB_DIR/arch"; else echo x86_64; fi ;; esac
exit 0
STUB
cat > "$stubs/scp" <<'STUB'
#!/usr/bin/env bash
echo "scp $*" >> "$STUB_LOG"
exit 0
STUB
cat > "$stubs/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker $*" >> "$STUB_LOG"
case "$1" in save) printf 'image' ;; esac
exit 0
STUB
cat > "$stubs/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl $*" >> "$STUB_LOG"
out=""
while [ $# -gt 0 ]; do
  [ "$1" = -o ] && out="$2"
  shift
done
status=SUCCESS
[ -f "$STUB_DIR/curl_status" ] && status="$(cat "$STUB_DIR/curl_status")"
[ -n "$out" ] && echo "{\"status\":\"$status\"}" > "$out"
exit 0
STUB
chmod +x "$stubs/ssh" "$stubs/scp" "$stubs/docker" "$stubs/curl"

secrets_json() {  # [fragment]: the deploy-time secrets; the fragment adds keys to the server object
  printf '{"server":{"ip":"203.0.113.7","user":"deploy","ssh_key_b64":"a2V5"%s},"app":{"domain":"app.example.test"},"porkbun":{"apikey":"pk-test","secretapikey":"sk-test"},"optional_setting":""}\n' "${1:-}"
}

make_fixture() {  # dir: a project with a deploy folder that a deploy reads
  local dir="$1" d="$1/proj/deploy"
  mkdir -p "$d/.deploy" "$d/docker" "$d/caddy"
  printf '%s\n' "DOCKERFILE=deploy/docker/Dockerfile.prod" \
    "COMPOSE_FILES=docker-compose.base.yml docker-compose.remote.yml" \
    "PROXY_TEMPLATE=caddy/site.caddy.template" "SERVER_APPS_DIR=/srv/apps" "DNS=" > "$d/deploy.config"
  printf '%s\n' "CONTAINER_NAME=" "IMAGE_NAME=" "APP_PORT=" "# optional" "OPTIONAL_SETTING=" > "$d/.env.example"
  printf '%s\n' "CONTAINER_NAME=fixture-app" "IMAGE_NAME=fixture-app" "APP_PORT=26800" "OPTIONAL_SETTING=" > "$d/.env"
  secrets_json ',"host_key":"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFIXTURE"' > "$d/.deploy/secrets.json.example"
  secrets_json ',"host_key":"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFIXTURE"' > "$d/.deploy/secrets.json"
  echo "FROM scratch" > "$d/docker/Dockerfile.prod"
  echo "services: {}" > "$d/docker-compose.base.yml"
  echo "services: {}" > "$d/docker-compose.remote.yml"
  printf '%s\n' "{{DOMAIN}} {" "  reverse_proxy localhost:{{PORT}}" "}" > "$d/caddy/site.caddy.template"
  : > "$dir/log"
}

run_engine() {  # dir: runs deploy.sh on the fixture, sets rc and out
  local dir="$1"
  : > "$dir/log"
  set +e
  out="$(cd "$dir" && PATH="$stubs:$PATH" STUB_LOG="$dir/log" STUB_DIR="$dir" bash "$engine" "$dir/proj/deploy" 2>&1)"
  rc=$?
  set -e
}

expect_refusal() {  # name dir text: the run must exit 1, name the text and reach no server
  run_engine "$2"
  [ "$rc" -eq 1 ] || fail "$1: expected exit 1, got $rc: $out"
  case "$out" in *"$3"*) ;; *) fail "$1: output does not name '$3': $out" ;; esac
  [ ! -s "$2/log" ] || fail "$1: reached a server: $(cat "$2/log")"
  ok "$1"
}

# --- the deploy that runs ---------------------------------------------------
f="$work/ok"; mkdir -p "$f"; make_fixture "$f"
run_engine "$f"
[ "$rc" -eq 0 ] || fail "success: rc $rc: $out"
case "$out" in *"Deployed to https://app.example.test"*) ;; *) fail "success: no final line: $out" ;; esac
grep -q 'StrictHostKeyChecking=yes' "$f/log" || fail "success: ssh does not verify the host"
grep -q 'UserKnownHostsFile=' "$f/log" || fail "success: no known_hosts file"
! grep -q 'StrictHostKeyChecking=no' "$f/log" || fail "success: host checking disabled"
[ "$(grep -c '^scp ' "$f/log")" -eq 5 ] || fail "success: expected five copies: $(grep '^scp ' "$f/log")"
platform="$(awk -F'\t' '$1 == "x86_64" { print $2 }' "$here/platforms.txt")"
grep -q -F -- "--platform $platform" "$f/log" || fail "success: the image is not built for the server"
grep -q 'set -e' "$f/log.remote" || fail "success: the remote script does not stop on an error"
grep -q -F '/etc/caddy/sites/$container.caddy' "$f/log.remote" || fail "success: the proxy site is not written"
grep -q '/srv/apps/fixture-app' "$f/log" || fail "success: the app folder is not the configured one"
! grep -q '^curl ' "$f/log" || fail "success: DNS= is empty but a DNS call was made"
ok "the deploy runs with host checking on, copies five files and names the domain"

# --- the host key ------------------------------------------------------------
f="$work/nokey"; mkdir -p "$f"; make_fixture "$f"
secrets_json '' > "$f/proj/deploy/.deploy/secrets.json"
expect_refusal "a missing server.host_key refuses before any connection" "$f" "lacks server.host_key"

f="$work/mismatch"; mkdir -p "$f"; make_fixture "$f"
touch "$f/host_key_mismatch"
run_engine "$f"
[ "$rc" -eq 1 ] || fail "mismatch: expected exit 1, got $rc: $out"
case "$out" in *"does not match server.host_key"*"203.0.113.7"*) ;; *) fail "mismatch: does not name the host: $out" ;; esac
! grep -q '^scp ' "$f/log" || fail "mismatch: copied files to a server it did not verify"
! grep -q 'docker buildx' "$f/log" || fail "mismatch: built an image for an unverified server"
ok "a host key that does not match refuses and names the host"

# --- the key-presence gate -----------------------------------------------------
f="$work/noapp"; mkdir -p "$f"; make_fixture "$f"
printf '%s\n' "CONTAINER_NAME=fixture-app" "IMAGE_NAME=fixture-app" "OPTIONAL_SETTING=" > "$f/proj/deploy/.env"
expect_refusal "a key of .env.example missing from .env refuses" "$f" "lacks APP_PORT"

f="$work/emptyreq"; mkdir -p "$f"; make_fixture "$f"
printf '%s\n' "CONTAINER_NAME=" "IMAGE_NAME=fixture-app" "APP_PORT=26800" "OPTIONAL_SETTING=" > "$f/proj/deploy/.env"
expect_refusal "an empty key that is not optional refuses" "$f" "has no value for CONTAINER_NAME"

f="$work/nouser"; mkdir -p "$f"; make_fixture "$f"
secrets_json ',"host_key":"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFIXTURE"' | sed 's/"user":"deploy"/"user":""/' > "$f/proj/deploy/.deploy/secrets.json"
expect_refusal "an empty secret that is not optional refuses" "$f" "has no value for server.user"

f="$work/noapp2"; mkdir -p "$f"; make_fixture "$f"
secrets_json ',"host_key":"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFIXTURE"' | sed 's/"app":{"domain":"app.example.test"},//' > "$f/proj/deploy/.deploy/secrets.json"
expect_refusal "a secret of the example missing from the secrets file refuses" "$f" "lacks app.domain"

# --- deploy.config -------------------------------------------------------------
f="$work/badkey"; mkdir -p "$f"; make_fixture "$f"
echo "BOGUS=1" >> "$f/proj/deploy/deploy.config"
expect_refusal "an unknown key in deploy.config refuses" "$f" "unknown key BOGUS"

f="$work/nodns"; mkdir -p "$f"; make_fixture "$f"
grep -v '^DNS=' "$f/proj/deploy/deploy.config" > "$f/config.tmp"; mv "$f/config.tmp" "$f/proj/deploy/deploy.config"
expect_refusal "a key missing from deploy.config refuses" "$f" "DNS is missing"

f="$work/badpath"; mkdir -p "$f"; make_fixture "$f"
sed 's|^PROXY_TEMPLATE=.*|PROXY_TEMPLATE=../escape.tmpl|' "$f/proj/deploy/deploy.config" > "$f/config.tmp"; mv "$f/config.tmp" "$f/proj/deploy/deploy.config"
expect_refusal "a path with .. in deploy.config refuses" "$f" "PROXY_TEMPLATE must be a relative path"

# --- the architecture ------------------------------------------------------------

f="$work/arch"; mkdir -p "$f"; make_fixture "$f"
echo "riscv64" > "$f/arch"
run_engine "$f"
[ "$rc" -eq 1 ] || fail "arch: expected exit 1, got $rc: $out"
case "$out" in *"unsupported architecture on 203.0.113.7: riscv64"*) ;; *) fail "arch: not named: $out" ;; esac
! grep -q 'docker buildx' "$f/log" || fail "arch: built an image for an architecture with no platform"
ok "an architecture with no platform line refuses before the build"

# --- DNS -------------------------------------------------------------------------
f="$work/dns"; mkdir -p "$f"; make_fixture "$f"
sed 's|^DNS=.*|DNS=porkbun|' "$f/proj/deploy/deploy.config" > "$f/config.tmp"; mv "$f/config.tmp" "$f/proj/deploy/deploy.config"
run_engine "$f"
[ "$rc" -eq 0 ] || fail "dns: rc $rc: $out"
case "$out" in *"DNS updated: app.example.test -> 203.0.113.7"*) ;; *) fail "dns: not updated: $out" ;; esac
grep -q 'deleteByNameType/example.test/A/app' "$f/log" || fail "dns: the old record is not deleted first"
[ "$(grep -c '^curl ' "$f/log")" -eq 2 ] || fail "dns: expected two calls: $(grep '^curl ' "$f/log")"
! grep -q -E 'pk-test|sk-test' "$f/log" || fail "dns: a key reached a command line"
ok "the DNS step runs the adapter with the keys off the command line"

f="$work/dnsfail"; mkdir -p "$f"; make_fixture "$f"
sed 's|^DNS=.*|DNS=porkbun|' "$f/proj/deploy/deploy.config" > "$f/config.tmp"; mv "$f/config.tmp" "$f/proj/deploy/deploy.config"
echo ERROR > "$f/curl_status"
run_engine "$f"
[ "$rc" -eq 0 ] || fail "dnsfail: a DNS failure stopped the deploy: rc $rc: $out"
case "$out" in *"DNS update failed for app.example.test; continuing"*) ;; *) fail "dnsfail: no notice: $out" ;; esac
ok "a DNS failure is named and the deploy goes on"

f="$work/dnsmissing"; mkdir -p "$f"; make_fixture "$f"
sed 's|^DNS=.*|DNS=dns/absent.sh|' "$f/proj/deploy/deploy.config" > "$f/config.tmp"; mv "$f/config.tmp" "$f/proj/deploy/deploy.config"
expect_refusal "a DNS adapter that is not there refuses" "$f" "DNS adapter not found"

echo "deploy_test: all cases pass"
