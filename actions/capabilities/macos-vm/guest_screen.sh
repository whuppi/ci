#!/usr/bin/env bash
# Sets, in the arm64 system's first boot, what its next boot finds at the screen.
#
# The first boot has no graphics device. Without a display macOS logs nobody in, so these
# settings are written now, as the user runner over ssh, and the machine is started again
# with the device (screen_arm64.sh).
#
#   device   nobody is logged in. Cirrus Labs' images log their user admin in by
#            themselves as soon as a display is there; that is taken away, since a
#            session at the screen takes memory that a headless browser does not need
#   login    runner is logged in by itself: /etc/kcpassword holds its password as the
#            login window reads it, which the caller gives in hex. Setting it with
#            sysadminctl does not return in this guest. /usr/local/bin/in-session puts a
#            command into runner's session at the screen: sshd starts a command outside
#            it, where a program reaches no window server. The first login shows no
#            assistant, the screen never locks, and the desktop is calm
#
# A calm desktop is one that lavapipe has little to draw for: no transparency, no motion,
# no window animations, no crash dialogs, and the agents of the wallpaper, the widgets and
# the notification centre switched off. A setting of these that is refused is named, and
# the exit code is 3: the row goes on, only slower. Every other failure is 1.
#
# SETUP_ROOT is for the offline test: a folder put before the system's own.
#
# Usage: guest_screen.sh device
#        guest_screen.sh login <the bytes of /etc/kcpassword in hex>
set -euo pipefail

root="${SETUP_ROOT:-}"
level="${1:?usage: guest_screen.sh device | login <hex>}"
window="$root/Library/Preferences/com.apple.loginwindow"

refused=0
calm() { # calm <what> <command…>
  local what="$1" said
  shift
  if said="$("$@" 2>&1)"; then
    echo "macos-vm: screen: $what"
  else
    echo "macos-vm: screen: could not set: $what" >&2
    # The refused command's own words, which say why.
    if [ -n "$said" ]; then printf '%s\n' "$said" | sed 's/^/macos-vm: screen:   /' >&2; fi
    refused=3
  fi
}

# agents_off: the agents that draw behind and beside the windows, for runner's logins.
agents_off() {
  local file label uid domain said status=0
  uid="$(id -u)"
  for file in "$root"/System/Library/LaunchAgents/*.plist; do
    case "$(basename "$file" | tr 'A-Z' 'a-z')" in
      *wallpaper* | *chronod* | *notificationcenterui*) ;;
      *) continue ;;
    esac
    label="$(plutil -extract Label raw "$file" 2>&1)" || {
      echo "the agent of $file has no label to switch off: $label"
      status=1
      continue
    }
    for domain in user gui; do
      said="$(sudo launchctl disable "$domain/$uid/$label" 2>&1)" || {
        echo "the agent $label was refused in $domain/$uid, exit $?: $said"
        status=1
      }
    done
  done
  return "$status"
}

case "$level" in
  device)
    sudo rm -f "$root/etc/kcpassword"
    # A system that logs nobody in has no such setting, which is the state asked for.
    sudo defaults delete "$window" autoLoginUser > /dev/null 2>&1 || true
    echo "macos-vm: screen: nobody is logged in by the system itself" ;;
  login)
    hex="${2:?guest_screen.sh: login needs the bytes of /etc/kcpassword in hex}"
    printf '%s' "$hex" | xxd -r -p | sudo tee "$root/etc/kcpassword" > /dev/null
    sudo chown root:wheel "$root/etc/kcpassword"
    sudo chmod 600 "$root/etc/kcpassword"
    sudo defaults write "$window" autoLoginUser -string runner
    echo "macos-vm: screen: runner is logged in by the system itself"

    # sudo with a terminal of its own would cut a copy that is piped through it.
    printf 'Defaults !use_pty\n' | sudo tee "$root/etc/sudoers.d/in-session" > /dev/null
    sudo chmod 440 "$root/etc/sudoers.d/in-session"
    sudo mkdir -p "$root/usr/local/bin"
    sudo tee "$root/usr/local/bin/in-session" > /dev/null <<'SESSION'
#!/bin/bash
# Runs the command sshd was asked for in the session at the screen of the user it was
# asked as. A folder for temporary files is the session's own, which sudo does not hand on.
exec sudo -n launchctl asuser "$(id -u)" sudo -n -u "$(id -un)" -H /bin/zsh -c \
  'export TMPDIR="$(getconf DARWIN_USER_TEMP_DIR)"; eval "$1"' zsh "${SSH_ORIGINAL_COMMAND:-}"
SESSION
    sudo chmod 755 "$root/usr/local/bin/in-session"

    # No assistant at runner's first login: what admin has seen, and this system's own numbers.
    sudo touch "$root/var/db/.AppleSetupDone"
    sudo plutil -convert xml1 -o - "$root/Users/admin/Library/Preferences/com.apple.SetupAssistant.plist" |
      defaults import com.apple.SetupAssistant - || echo "macos-vm: screen: admin has no settings of the assistant"
    defaults write com.apple.SetupAssistant LastSeenBuddyBuildVersion "$(sw_vers -buildVersion)"
    defaults write com.apple.SetupAssistant LastSeenCloudProductVersion "$(sw_vers -productVersion)"
    for seen in Accessibility CloudSetup Privacy Siri SiriSetup ScreenTime Appearance TouchIDSetup ApplePaySetup TrueTone Intelligence; do
      defaults write com.apple.SetupAssistant "DidSee$seen" -bool true
    done
    # A screen saver would lock the screen under a long row.
    defaults -currentHost write com.apple.screensaver idleTime -int 0

    calm "no transparency" defaults write com.apple.universalaccess reduceTransparency -bool true
    calm "no motion" defaults write com.apple.universalaccess reduceMotion -bool true
    calm "no window animations" defaults write NSGlobalDomain NSAutomaticWindowAnimationsEnabled -bool false
    calm "no crash dialogs for runner" defaults write com.apple.CrashReporter DialogType none
    calm "no crash dialogs for the system" sudo defaults write "$root/Library/Preferences/com.apple.CrashReporter" DialogType none
    calm "no wallpaper, widgets or notification centre" agents_off ;;
  *)
    echo "usage: guest_screen.sh device | login <hex>" >&2
    exit 2 ;;
esac
sync
exit "$refused"  # passes: 3 when a setting of the calm desktop was refused
