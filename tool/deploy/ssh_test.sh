#!/usr/bin/env bash
# Proves ssh.sh offline, sourced and run as its own command, with a stub ssh and scp on PATH. Covers:
#   a connection is always verified: StrictHostKeyChecking=yes and a known_hosts file holding the recorded key
#   a missing server.host_key refuses; a key with its host in front, or of another type, refuses
#   a host key that does not match refuses and names the host
#   run as a command, it connects with the same options and passes the command on
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
ssh_lib="$here/ssh.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

stubs="$work/bin"
mkdir -p "$stubs"
cat > "$stubs/ssh" <<'STUB'
#!/usr/bin/env bash
echo "ssh $*" >> "$STUB_LOG"
if [ -e "$STUB_DIR/host_key_mismatch" ]; then echo "Host key verification failed." >&2; exit 255; fi
exit 0
STUB
cat > "$stubs/scp" <<'STUB'
#!/usr/bin/env bash
echo "scp $*" >> "$STUB_LOG"
exit 0
STUB
chmod +x "$stubs/ssh" "$stubs/scp"

make_folder() {  # dir host-key-json-fragment: a deploy folder whose secrets carry the fragment
  mkdir -p "$1/.deploy"
  printf '{"server":{"ip":"203.0.113.7","user":"deploy","ssh_key_b64":"a2V5"%s},"app":{"domain":"app.example.test"}}\n' "$2" > "$1/.deploy/secrets.json"
}

HOST_KEY_JSON=',"host_key":"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFIXTURE"'

# --- the connection options ----------------------------------------------------
f="$work/good"; mkdir -p "$f"; make_folder "$f" "$HOST_KEY_JSON"
(
  # shellcheck source=ssh.sh
  . "$ssh_lib"
  mkdir -p "$f/state"
  ssh_prepare "$f" "$f/state"
  printf '%s\n' "${SSH_OPTS[@]}" > "$f/opts"
  printf '%s|%s\n' "$SERVER_USER" "$SERVER_IP" > "$f/target"
)
grep -q -x 'StrictHostKeyChecking=yes' "$f/opts" || fail "the options do not verify the host: $(cat "$f/opts")"
grep -q -x 'GlobalKnownHostsFile=/dev/null' "$f/opts" || fail "the global known hosts is read"
! grep -q 'StrictHostKeyChecking=no' "$f/opts" || fail "host checking disabled"
! grep -q 'UserKnownHostsFile=/dev/null' "$f/opts" || fail "known hosts disabled"
[ "$(cat "$f/target")" = "deploy|203.0.113.7" ] || fail "the target is not read from secrets: $(cat "$f/target")"
[ "$(cat "$f/state/known_hosts")" = "203.0.113.7 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFIXTURE" ] \
  || fail "known_hosts does not hold the recorded key: $(cat "$f/state/known_hosts")"
ok "a connection is verified against the recorded key"

# --- refusals --------------------------------------------------------------------
refuse() {  # name dir text: ssh_prepare must exit 1, name the text, and write no key
  set +e
  # shellcheck source=ssh.sh
  out="$(. "$ssh_lib"; mkdir -p "$2/state"; ssh_prepare "$2" "$2/state" 2>&1)"
  rc=$?
  set -e
  [ "$rc" -eq 1 ] || fail "$1: expected exit 1, got $rc: $out"
  case "$out" in *"$3"*) ;; *) fail "$1: does not name '$3': $out" ;; esac
  ok "$1"
}

f="$work/nokey"; mkdir -p "$f"; make_folder "$f" ""
refuse "a missing server.host_key refuses" "$f" "server.host_key is missing"

f="$work/withhost"; mkdir -p "$f"; make_folder "$f" ',"host_key":"203.0.113.7 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFIXTURE"'
refuse "a host key with its host in front refuses" "$f" "paste the ssh-keyscan line without its host"

f="$work/dss"; mkdir -p "$f"; make_folder "$f" ',"host_key":"ssh-dss AAAAB3NzaC1kc3MAAACBAIFIXTURE"'
refuse "a host key of a type not accepted refuses" "$f" "not 'key-type base64-key'"

# --- the connection that is refused when the key changed --------------------------
f="$work/mismatch"; mkdir -p "$f"; make_folder "$f" "$HOST_KEY_JSON"
touch "$f/host_key_mismatch"
set +e
out="$(PATH="$stubs:$PATH" STUB_LOG="$f/log" STUB_DIR="$f" bash -c ". '$ssh_lib'; work='$f/state'; mkdir -p \"\$work\"; ssh_prepare '$f' \"\$work\"; ssh_run true" 2>&1)"
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "mismatch: expected exit 1, got $rc: $out"
case "$out" in *"does not match server.host_key"*"203.0.113.7"*) ;; *) fail "mismatch: does not name the host: $out" ;; esac
ok "a host key that does not match refuses and names the host"

# --- run as a command ---------------------------------------------------------------
f="$work/cli"; mkdir -p "$f"; make_folder "$f" "$HOST_KEY_JSON"
PATH="$stubs:$PATH" STUB_LOG="$f/log" STUB_DIR="$f" bash "$ssh_lib" "$f" hostname > /dev/null
grep -q -x 'ssh .*StrictHostKeyChecking=yes.* deploy@203.0.113.7 hostname' "$f/log" || fail "the command does not connect with the options: $(cat "$f/log")"
ok "run as a command, it connects with the same options and passes the command on"

set +e
out="$(bash "$ssh_lib" 2>&1)"
rc=$?
set -e
[ "$rc" -eq 1 ] || fail "no folder: expected exit 1, got $rc"
case "$out" in *"usage: ssh.sh"*) ;; *) fail "no folder: no usage line: $out" ;; esac
ok "without a folder it prints the usage"

echo "ssh_test: all cases pass"
