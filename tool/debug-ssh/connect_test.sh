#!/usr/bin/env bash
# Proves connect.sh offline. Stubs stand in for gh (the artifact of a run), curl (whether the
# tunnel's name resolves), uname, the download script, cloudflared and ssh (what it is asked).
# Covers:
#   the host key line is checked: its shape, and that the run has a tunnel at its host
#   of a run with several tunnels, the login of the line's own is used, also when its artifact
#           comes after another's
#   a connection is pinned to the line: StrictHostKeyChecking=yes and a known_hosts file of that
#           line, mode 600, removed when the script ends; no option that turns checking off
#   the line comes from the third argument, or from standard input with -
#   ssh goes through cloudflared: DEBUG_SSH_CLOUDFLARED, else the one on PATH, else the pinned
#           release of this machine, downloaded once
#   a name that does not resolve yet is waited for, and one that never does fails saying so
#   the command after the line is passed to ssh, and ssh's status comes back
#   a run that ends without a tunnel fails with the reason
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
connect="$here/connect.sh"
# shellcheck source=/dev/null
source "$here/../versions.env"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

stubs="$work/bin"
mkdir -p "$stubs" "$work/fixture" "$work/build" "$work/onpath"
cat > "$stubs/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$LOG"
case "$1 $2" in
  "run download")
    [ -z "${NO_ARTIFACT:-}" ] || exit 1
    dest=""
    while [ $# -gt 0 ]; do
      [ "$1" = -D ] && dest="$2"
      shift
    done
    # The artifacts in the folder ARTIFACTS names; the first LATE looks get the folder "first".
    from="${ARTIFACTS:-one}"
    [ "$(grep -c '^gh run download' "$LOG")" -gt "${LATE:-0}" ] || from=first
    mkdir -p "$dest"
    cp -R "$FIXTURE/$from/." "$dest/"
    ;;
  "run view") echo "${RUN_STATUS:-completed}" ;;
esac
exit 0
STUB
cat > "$stubs/ssh" <<'STUB'
#!/usr/bin/env bash
echo "ssh $*" >> "$LOG"
for a in "$@"; do
  case "$a" in
    UserKnownHostsFile=*)
      f="${a#UserKnownHostsFile=}"
      ls -l "$f" | cut -c1-10 >> "$LOG.during"
      cat "$f" >> "$LOG.during"
      ;;
  esac
done
exit "${SSH_RC:-0}"
STUB
# curl: the name is unknown (status 6) for the first UNRESOLVED looks.
cat > "$stubs/curl" <<'STUB'
#!/usr/bin/env bash
echo "curl $*" >> "$LOG"
[ "$(grep -c '^curl ' "$LOG")" -gt "${UNRESOLVED:-0}" ] || exit 6
STUB
cat > "$stubs/uname" <<'STUB'
#!/usr/bin/env bash
case "$1" in -m) echo "${UNAME_M:-arm64}" ;; *) echo "${UNAME_S:-Darwin}" ;; esac
STUB
# fetch.sh <url> <sha> <dest>
cat > "$work/fetch.sh" <<'STUB'
#!/usr/bin/env bash
echo "fetch $1 $2" >> "$LOG"
[ -z "${FETCH_FAILS:-}" ] || exit 1
case "$1" in
  *.tgz) cp "$FIXTURE/cloudflared.tgz" "$3" ;;
  *) cp "$FIXTURE/../build/cloudflared" "$3" ;;
esac
STUB
printf '#!/usr/bin/env bash\n' > "$work/build/cloudflared"
cp "$work/build/cloudflared" "$work/onpath/cloudflared"
cp "$work/build/cloudflared" "$work/chosen"
chmod +x "$stubs"/* "$work/build/cloudflared" "$work/onpath/cloudflared" "$work/chosen"
tar -czf "$work/fixture/cloudflared.tgz" -C "$work/build" cloudflared

TUNNEL=four-random-test-words.trycloudflare.com
artifact() { # artifact <set> <login> <first label of the host>: one artifact of a set, as the action uploads it
  local to="$work/fixture/$1/ssh-info-$3"
  mkdir -p "$to"
  printf '%s@%s.trycloudflare.com\n' "$2" "$3" > "$to/connect.txt"
  printf '%s.trycloudflare.com\n' "$3" > "$to/host.txt"
}
artifact one runner four-random-test-words
artifact first runneradmin a-first-job-tunnel
artifact two runneradmin a-first-job-tunnel
artifact two runner four-random-test-words
LINE="$TUNNEL ssh-ed25519 AAAAHOSTPUBLIC"
RELEASE="https://github.com/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION"
CACHED="$work/cache/whuppi-ci/cloudflared-$CLOUDFLARED_VERSION/cloudflared"

# run <expected exit> <line-argument-or-> [env...] -- [command...]: one run, output in $out, calls in $work/log.
# PATH holds the stubs and the system's own folders, so a cloudflared installed here is not found.
run() {
  local want="$1" line="$2" got=0
  shift 2
  local env_args=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do env_args+=("$1"); shift; done
  [ "${1:-}" = -- ] && shift
  : > "$work/log"; rm -f "$work/log.during"
  set +e
  out="$(env PATH="$stubs:/usr/bin:/bin" LOG="$work/log" FIXTURE="$work/fixture" XDG_CACHE_HOME="$work/cache" \
    DEBUG_SSH_FETCH="$work/fetch.sh" DEBUG_SSH_CLOUDFLARED="$work/chosen" DEBUG_SSH_RESOLVE_PAUSE=0.05 DEBUG_SSH_ARTIFACT_PAUSE=0.05 \
    ${env_args[@]+"${env_args[@]}"} \
    bash "$connect" owner/repo 42 "$line" "$@" 2>&1)"
  got=$?
  set -e
  if [ "$got" != "$want" ]; then fail "exit $got, expected $want: $out"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
no_ssh() { if grep '^ssh ' "$work/log" > /dev/null; then fail "ssh ran: $1"; fi; }
says() { case "$out" in *"$1"*) ;; *) fail "the output lacks '$1': $out" ;; esac; }

# --- the line -----------------------------------------------------------------

run 2 'not a host key line'
says "the host key line must be the job's line: <words>.trycloudflare.com ssh-ed25519 <key>"
[ ! -s "$work/log" ] || fail "a bad line reached gh or ssh"
ok "a line that is not the job's refuses before anything runs"

run 2 '[relay.example]:40123 ssh-ed25519 AAAAHOSTPUBLIC'
says "the host key line must be the job's line: <words>.trycloudflare.com ssh-ed25519 <key>"
[ ! -s "$work/log" ] || fail "a line with a port reached gh or ssh"
ok "a line of the form [host]:port refuses, naming the form that is taken"

run 2 "$TUNNEL ssh-rsa AAAARSA"
ok "a line of another key type refuses"

run 2 'ssh-ed25519 AAAAHOSTPUBLIC'
run 2 'trycloudflare.com.example.org ssh-ed25519 AAAAHOSTPUBLIC'
run 2 "*.trycloudflare.com ssh-ed25519 AAAAHOSTPUBLIC"
ok "a line without a tunnel's host refuses"

run 1 'other-words.trycloudflare.com ssh-ed25519 AAAAHOSTPUBLIC'
says "the run has tunnels at $TUNNEL; the line is for other-words.trycloudflare.com"
no_ssh "for another host than the artifact's"
ok "a line for another host than the artifact's refuses before ssh"

run 1 'other-words.trycloudflare.com ssh-ed25519 AAAAHOSTPUBLIC' ARTIFACTS=two
says "the run has tunnels at a-first-job-tunnel.trycloudflare.com, $TUNNEL; the line is for other-words.trycloudflare.com"
no_ssh "for a host that none of the artifacts names"
ok "a line for none of a run's tunnels refuses, naming them all"

run 1 'other-words.trycloudflare.com ssh-ed25519 AAAAHOSTPUBLIC' ARTIFACTS=two RUN_STATUS=in_progress DEBUG_SSH_ARTIFACT_LIMIT=0.2
says "the line is for other-words.trycloudflare.com"
[ "$(grep -c '^gh run download' "$work/log")" -gt 1 ] || fail "the artifacts of a running job were looked at once"
ok "while the run goes on, the line's own artifact is waited for up to the limit"

mkdir -p "$work/fixture/forged/ssh-info-four-random-test-words"
printf '%s\n' "$TUNNEL" > "$work/fixture/forged/ssh-info-four-random-test-words/host.txt"
printf -- '-oProxyCommand=x@%s\n' "$TUNNEL" > "$work/fixture/forged/ssh-info-four-random-test-words/connect.txt"
run 1 "$LINE" ARTIFACTS=forged
says "the run's ssh-info artifact does not hold <login>@$TUNNEL"
no_ssh "with an artifact that is no login and host"
ok "an artifact that holds anything but a login and a tunnel's host refuses before ssh"

# --- a run with several tunnels --------------------------------------------------------

run 0 "$LINE" ARTIFACTS=two
has "$work/log" " runner@$TUNNEL"
run 0 'a-first-job-tunnel.trycloudflare.com ssh-ed25519 AAAAHOSTPUBLIC' ARTIFACTS=two
has "$work/log" " runneradmin@a-first-job-tunnel.trycloudflare.com"
ok "of two tunnels in one run, the line's own is used, whichever it is"

run 0 "$LINE" ARTIFACTS=two LATE=2 RUN_STATUS=in_progress
has "$work/log" " runner@$TUNNEL"
[ "$(grep -c '^gh run download' "$work/log")" = 3 ] || fail "the artifacts were not looked at again: $(cat "$work/log")"
ok "another job's artifact that comes first does not end the wait for the line's own"

# --- the connection ---------------------------------------------------------------

run 0 "$LINE"
has "$work/log" "StrictHostKeyChecking=yes"
has "$work/log" "GlobalKnownHostsFile=/dev/null"
has "$work/log" "runner@$TUNNEL"
hasnt "$work/log" "StrictHostKeyChecking=no"
hasnt "$work/log" "accept-new"
hasnt "$work/log" "StrictHostKeyChecking=off"
hasnt "$work/log" "UserKnownHostsFile=/dev/null"
ok "the connection verifies the runner with ssh's own check, and no form that turns it off"

during="$(head -n 1 "$work/log.during")"
[ "$during" = "-rw-------" ] || fail "known_hosts during the call is not mode 600: $during"
[ "$(sed -n 2p "$work/log.during")" = "$LINE" ] || fail "known_hosts holds other than the line: $(cat "$work/log.during")"
ok "during the call, known_hosts is mode 600 and holds exactly the line"

known="$(sed -n 's/.*UserKnownHostsFile=\([^ ]*\).*/\1/p' "$work/log")"
[ -n "$known" ] && [ ! -e "$known" ] || fail "known_hosts was left behind: $known"
ok "known_hosts is removed when the script ends"

run 0 "$LINE" -- uname -a
has "$work/log" "runner@$TUNNEL uname -a"
ok "the command after the line is passed to ssh"

run 255 "$LINE" SSH_RC=255
ok "ssh's own status comes back as the script's"

printf '%s\n' "$LINE" > "$work/line.txt"
run 0 - < "$work/line.txt"
has "$work/log.during" "$LINE"
ok "with - the line is read from standard input"

# --- cloudflared --------------------------------------------------------------------

run 0 "$LINE" PATH="$work/onpath:$stubs:/usr/bin:/bin"
has "$work/log" "ProxyCommand=$work/chosen access tcp --hostname %h"
hasnt "$work/log" "fetch "
ok "DEBUG_SSH_CLOUDFLARED is used before the one on PATH"

run 1 "$LINE" DEBUG_SSH_CLOUDFLARED="$work/no-such"
says "DEBUG_SSH_CLOUDFLARED is not a program: $work/no-such"
no_ssh "without a cloudflared"
ok "a DEBUG_SSH_CLOUDFLARED that is no program refuses"

run 0 "$LINE" DEBUG_SSH_CLOUDFLARED= PATH="$work/onpath:$stubs:/usr/bin:/bin"
has "$work/log" "ProxyCommand=$work/onpath/cloudflared access tcp --hostname %h"
hasnt "$work/log" "fetch "
ok "the cloudflared on PATH is used before a download"

run 1 "$LINE" DEBUG_SSH_CLOUDFLARED= FETCH_FAILS=1
[ ! -e "$CACHED" ] || fail "a download that failed reached the cache"
no_ssh "after a download that failed"
ok "a download that fails ends the script and leaves no program behind"

while read -r system arch asset sha; do
  rm -rf "${work:?}/cache"
  run 0 "$LINE" DEBUG_SSH_CLOUDFLARED= UNAME_S="$system" UNAME_M="$arch"
  has "$work/log" "fetch $RELEASE/$asset $sha"
  has "$work/log" "ProxyCommand=$CACHED access tcp --hostname %h"
  [ -x "$CACHED" ] || fail "$system $arch: no program in the cache"
done <<EOF
Darwin arm64 cloudflared-darwin-arm64.tgz $CLOUDFLARED_SHA256_MACOS_ARM64
Darwin x86_64 cloudflared-darwin-amd64.tgz $CLOUDFLARED_SHA256_MACOS_X64
Linux x86_64 cloudflared-linux-amd64 $CLOUDFLARED_SHA256_LINUX_X64
Linux aarch64 cloudflared-linux-arm64 $CLOUDFLARED_SHA256_LINUX_ARM64
EOF
run 0 "$LINE" DEBUG_SSH_CLOUDFLARED=
hasnt "$work/log" "fetch "
ok "the pinned cloudflared of each machine is downloaded, once"

run 1 "$LINE" DEBUG_SSH_CLOUDFLARED= XDG_CACHE_HOME="$work/empty" UNAME_S=MINGW64_NT UNAME_M=x86_64
says "no pinned cloudflared for MINGW64_NT x86_64"
ok "a machine with no pinned cloudflared refuses"

mkdir -p "$work/a 100% path"; cp "$work/chosen" "$work/a 100% path/cloudflared"
run 0 "$LINE" DEBUG_SSH_CLOUDFLARED="$work/a 100% path/cloudflared"
has "$work/log" "/a\\ 100%%\\ path/cloudflared access tcp --hostname %h"
ok "a space and a percent sign in cloudflared's path are quoted for ssh and its shell"

# --- the wait for the name ------------------------------------------------------------

run 0 "$LINE" UNRESOLVED=2
[ "$(grep -c '^curl ' "$work/log")" = 3 ] || fail "the name was not looked up again: $(cat "$work/log")"
ok "a name that does not resolve yet is waited for"

run 1 "$LINE" UNRESOLVED=1000 DEBUG_SSH_RESOLVE_LIMIT=0.2
says "waiting up to 0.2 seconds for $TUNNEL to resolve"
says "$TUNNEL did not resolve in 0.2 seconds"
no_ssh "for a name that does not resolve"
ok "a name that never resolves fails, saying so, before ssh"

run 1 "$LINE" NO_ARTIFACT=1
says "ended without opening a tunnel"
no_ssh "for a run with no tunnel"
ok "a run that ends without a tunnel fails with the reason"

echo "connect_test: all cases pass"
