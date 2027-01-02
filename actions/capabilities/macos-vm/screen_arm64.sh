#!/usr/bin/env bash
# Gives the running arm64 machine its screen: sets the guest up for it, switches the guest
# off, and starts it again with the graphics device, without the guest agent's port where
# the agent is off.
#
# boot_macos_vm.sh calls it after the run's key is in, for a row whose level is device or
# login (screen_level.sh says which rows). In order: guest_screen.sh writes the guest's
# settings; the guest shuts down, and is ended when it does not in time, its settings
# being synced to the disk by then; boot_arm64.sh starts the same disk with the device;
# ssh answers again.
#
#   device   what runs while nobody is logged in is halted again, as at the first boot
#            (guest_quiet.sh). The row's commands run as before
#   login    the wait is for the session at the screen itself: a command sent there must
#            answer from the session `Aqua` as runner. macOS names runner the screen's
#            owner some time before that session takes commands, and a command sent in
#            between runs outside it. Then sshd is told to put every command of runner
#            into the session, so the row's scripts stay as they are. A setup assistant
#            that is open over the desktop is ended, and one that comes back is a warning
#
# At the end macOS must list a display with Metal; a machine that lists none has no screen
# for the row and is red here, not in the row.
#
# Usage: screen_arm64.sh <image folder> <system folder> <state folder> <cpus> <memory in MB> <ssh port> <device|login>
: "${MACOS_VM_SCREEN_LIMIT:=900}"   # seconds the session at the screen may take to answer, after ssh does
: "${MACOS_VM_SCREEN_PAUSE:=10}"    # seconds between two asks of that session
: "${MACOS_VM_ASSISTANT_PAUSE:=10}" # seconds before the setup assistant is looked for, and again after it was ended
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
[ $# -eq 7 ] || { echo "usage: $0 <image folder> <system folder> <state folder> <cpus> <memory in MB> <ssh port> <device|login>" >&2; exit 2; }
vm="$(cd "$3" && pwd)"
level="$7"
source "$here/macos_vm_lib.sh"
case "$level" in device | login) ;; *) vm_fail "the screen to give is device or login, got '$level'" ;; esac
began=$SECONDS

# /etc/kcpassword: the password, here the user's own name, xored with Apple's fixed bytes
# and filled to a multiple of 12.
hex=""
if [ "$level" = login ]; then
  hex="$(python3 -c 'import sys
key = bytes.fromhex("7d895223d2bcddeaa3b91f")
word = sys.argv[1].encode()
word = word.ljust((len(word) // 12 + 1) * 12, b"\0")
print(bytes(c ^ key[i % 11] for i, c in enumerate(word)).hex())' runner)"
fi

code=0
set_guest() {
  vm_ssh "cat > /tmp/screen.sh && bash /tmp/screen.sh $level $hex < /dev/null" < "$here/guest_screen.sh"
}
bounded "$MACOS_VM_TRY_LIMIT" set_guest || code=$?
case "$code" in
  0) ;;
  3) echo "::warning::macos-vm: not every setting of a calm desktop was taken, so the screen costs more to draw" >&2 ;;
  *) vm_fail "the guest could not be set up for its screen (exit $code)" ;;
esac


# The second start drops the guest agent's port (boot_arm64.sh) only where the guest says the
# agent is off: with it on and no port, the guest shuts itself down. Anything else keeps it.
agent_off=false
said="$(bounded_out "$MACOS_VM_TRY_LIMIT" vm_ssh 'sudo launchctl print-disabled system')" || said=""
if grep -qE '"org\.cirruslabs\.tart-guest-daemon" => (disabled|true)' <<< "$said"; then
  agent_off=true
else
  echo "::warning::macos-vm: the guest does not say its guest agent is off, so the second start keeps the agent's port" >&2
fi

bounded "$MACOS_VM_TRY_LIMIT" vm_ssh 'sudo shutdown -h now' || true
if ! vm_wait_end; then
  echo "macos-vm: the guest did not switch itself off in $MACOS_VM_END_LIMIT seconds, so it is ended"
  vm_quit
fi
MACOS_VM_AGENT_OFF="$agent_off" MACOS_VM_GRAPHICS=true bash "$here/boot_arm64.sh" "$1" "$2" "$vm" "$4" "$5" "$6"

# answers, in_session: 0 for yes, 1 for not yet, 2 when the machine has ended.
answers() {
  vm_alive || return 2
  bounded "$MACOS_VM_TRY_LIMIT" vm_ssh true || return 1
}
# waited <status of wait_until> <what did not happen in time>
waited() {
  case "$1" in
    0) ;;
    2) vm_fail "the machine with the graphics device ended; it said: $(vm_last_words)" ;;
    *) vm_fail "$2" ;;
  esac
}
code=0
WAIT_SUBJECT=macos-vm wait_until "$MACOS_VM_LOGIN_LIMIT" "$MACOS_VM_LOGIN_PAUSE" answers || code=$?
waited "$code" "ssh did not answer within $MACOS_VM_LOGIN_LIMIT seconds of the start with the graphics device"
echo "macos-vm: ssh answered again, $((SECONDS - began)) s after the first boot's end began"

if [ "$level" = device ]; then
  quiet() {
    vm_ssh 'bash -s' < "$here/guest_quiet.sh"
  }
  bounded "$MACOS_VM_TRY_LIMIT" quiet || echo "::warning::macos-vm: not everything a row never needs could be switched off, so the machine stays busy for longer" >&2
else
  # What the guest runs to say which session a command is in, and as whom.
  where="echo \"\$(launchctl managername) \$(id -un)\""
  in_session() {
    local said
    vm_alive || return 2
    said="$(bounded_out "$MACOS_VM_TRY_LIMIT" vm_ssh "SSH_ORIGINAL_COMMAND='$where' /usr/local/bin/in-session")" || return 1
    [ "$said" = "Aqua runner" ]
  }
  code=0
  WAIT_SUBJECT=macos-vm wait_until "$MACOS_VM_SCREEN_LIMIT" "$MACOS_VM_SCREEN_PAUSE" in_session || code=$?
  if [ "$code" -ne 0 ] && [ "$code" -ne 2 ]; then
    owner="$(bounded_out "$MACOS_VM_TRY_LIMIT" vm_ssh 'stat -f %Su /dev/console' 2> /dev/null)" || owner="unknown"
  fi
  waited "$code" "runner's session at the screen took no command in $MACOS_VM_SCREEN_LIMIT seconds; the screen's owner is ${owner:-unknown}"
  force() {
    vm_ssh 'printf "Match User runner\n  ForceCommand /usr/local/bin/in-session\n" | sudo tee /etc/ssh/sshd_config.d/002-in-session.conf > /dev/null &&
      sudo chmod 644 /etc/ssh/sshd_config.d/002-in-session.conf && sudo /usr/sbin/sshd -t'
  }
  bounded "$MACOS_VM_TRY_LIMIT" force || vm_fail "sshd refuses the setting that puts a command into the session at the screen"
  said="$(bounded_out "$MACOS_VM_TRY_LIMIT" vm_ssh "$where")" || said="no answer"
  [ "$said" = "Aqua runner" ] || vm_fail "a command of the row would run in '$said', and not in runner's session at the screen"
  echo "macos-vm: runner is logged in, and every command runs in the session at the screen"

  # The setup assistant can open a window over the desktop although the keys say it was
  # seen, and macOS slows a page in a window behind it. So the screen is looked at, after a
  # pause: the window opens some seconds after the session answers.
  # Only runner's own, as guest_macos_setup.sh does: to end the one macOS runs as its
  # set-up user makes loginwindow drop the ssh connections 60 seconds later.
  assistant() {
    bounded "$MACOS_VM_TRY_LIMIT" vm_ssh 'pgrep -u "$(id -u)" -x "Setup Assistant" > /dev/null'
  }
  sleep "$MACOS_VM_ASSISTANT_PAUSE"
  look=0
  assistant || look=$?
  if [ "$look" = 0 ]; then
    bounded "$MACOS_VM_TRY_LIMIT" vm_ssh 'sudo pkill -u "$(id -u)" -x "Setup Assistant"' || true  # passes: the second look judges
    echo "macos-vm: screen: the setup assistant was open over the desktop, and was ended"
    sleep "$MACOS_VM_ASSISTANT_PAUSE"
    look=0
    assistant || look=$?
    [ "$look" != 0 ] || echo "::warning::macos-vm: the setup assistant is open again over the desktop, so a window of the row may be hidden behind it" >&2
  fi
  [ "$look" -le 1 ] || echo "::warning::macos-vm: could not look for the setup assistant over the desktop (exit $look)" >&2
fi

displays="$(bounded_out "$MACOS_VM_TRY_LIMIT" vm_ssh 'system_profiler SPDisplaysDataType' 2> /dev/null)" || displays=""
printf '%s\n' "$displays" | grep -E 'Chipset Model|Metal|Resolution' | sed 's/^ */macos-vm: screen: /' || true
printf '%s\n' "$displays" | grep Metal > /dev/null || vm_fail "macOS lists no display with Metal, so the row has no screen"
echo "macos-vm: the screen is ready ($level), after $((SECONDS - began)) s"
