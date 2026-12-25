#!/usr/bin/env bash
# Proves connect.sh offline. Stubs stand in for gh (the artifact of a run) and ssh (what it is
# asked). Covers:
#   the host key line is checked: its shape, and the port the artifact names
#   a connection is pinned to the line: StrictHostKeyChecking=yes and a known_hosts file of that
#           line, mode 600, removed when the script ends; no option that turns checking off
#   the line comes from the third argument, or from standard input with -
#   the command after the line is passed to ssh, and ssh's status comes back
#   a run that ends without a tunnel fails with the reason
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
connect="$here/connect.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

stubs="$work/bin"
mkdir -p "$stubs" "$work/fixture"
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
    mkdir -p "$dest/ssh-info-Linux"
    cp "$FIXTURE/connect.txt" "$FIXTURE/port.txt" "$dest/ssh-info-Linux/"
    ;;
  "run view") echo completed ;;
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
chmod +x "$stubs/gh" "$stubs/ssh"

printf 'ssh -p 40123 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/unused runner@bore.pub\n' > "$work/fixture/connect.txt"
printf '40123\n' > "$work/fixture/port.txt"
LINE='[bore.pub]:40123 ssh-ed25519 AAAAHOSTPUBLIC'

# run <expected exit> <line-argument-or-> [env...] -- [command...]: one run, output in $out, calls in $work/log
run() {
  local want="$1" line="$2" got=0
  shift 2
  local env_args=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do env_args+=("$1"); shift; done
  [ "${1:-}" = -- ] && shift
  : > "$work/log"; rm -f "$work/log.during"
  set +e
  out="$(env PATH="$stubs:$PATH" LOG="$work/log" FIXTURE="$work/fixture" ${env_args[@]+"${env_args[@]}"} \
    bash "$connect" owner/repo 42 "$line" "$@" 2>&1)"
  got=$?
  set -e
  if [ "$got" != "$want" ]; then fail "exit $got, expected $want: $out"; fi
}

has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

# --- the line -----------------------------------------------------------------

run 2 'not a host key line'
case "$out" in *"the host key line must be the job's line"*) ;; *) fail "a bad line: $out" ;; esac
[ ! -s "$work/log" ] || fail "a bad line reached gh or ssh"
ok "a line that is not the job's refuses before anything runs"

run 2 '[bore.pub]:40123 ssh-rsa AAAARSA'
ok "a line of another key type refuses"

run 2 '40123 ssh-ed25519 AAAAHOSTPUBLIC'
ok "a line without the bore host refuses"

run 1 '[bore.pub]:41000 ssh-ed25519 AAAAHOSTPUBLIC'
case "$out" in *"the run's tunnel is on port 40123, not 41000"*) ;; *) fail "a port that differs: $out" ;; esac
hasnt "$work/log" "ssh "
ok "a line for another port than the artifact's refuses before ssh"

# --- the connection ---------------------------------------------------------------

run 0 "$LINE"
has "$work/log" "StrictHostKeyChecking=yes"
has "$work/log" "GlobalKnownHostsFile=/dev/null"
has "$work/log" "-p 40123 runner@bore.pub"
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
has "$work/log" "runner@bore.pub uname -a"
ok "the command after the line is passed to ssh"

run 255 "$LINE" SSH_RC=255
ok "ssh's own status comes back as the script's"

printf '%s\n' "$LINE" > "$work/line.txt"
run 0 - < "$work/line.txt"
has "$work/log.during" "$LINE"
ok "with - the line is read from standard input"

run 1 "$LINE" NO_ARTIFACT=1
case "$out" in *"ended without opening a tunnel"*) ;; *) fail "a run with no tunnel: $out" ;; esac
[ ! -s "$work/log" ] || [ -z "$(grep '^ssh ' "$work/log" || true)" ] || fail "ssh ran for a run with no tunnel"  # passes: a test assertion: a failed grep is the passing case
ok "a run that ends without a tunnel fails with the reason"

echo "connect_test: all cases pass"
