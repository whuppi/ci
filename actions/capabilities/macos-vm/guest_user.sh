#!/bin/sh
# Runs in the recovery system's terminal: marks the installed system's setup as done and
# writes the job that makes the user at its next start (guest_first.sh), then shuts down.
#
# The last post, `written`, ends with the word done only when every file is in place;
# add_user.sh looks for it.
# SETUP_VOLUMES is for the offline test: the folder of the volumes.
H=http://10.0.2.2:8000
volumes="${SETUP_VOLUMES:-/Volumes}"
say() { curl -s --max-time 30 --data-binary @- "$H/$1" > /dev/null; }

for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
  if diskutil list | grep 'Mac - Data' > /dev/null; then break; fi
  sleep 10
done
diskutil mount "Mac - Data" 2>&1 | say mount
V=$(ls -d "$volumes/Mac - Data" "$volumes/Data" 2>/dev/null | sed -n 1p)
(diskutil list; ls "$volumes") 2>&1 | say volumes

write_all() {
  [ -n "$V" ] || { echo "no data volume"; return 1; }
  touch "$V/private/var/db/.AppleSetupDone" &&
    mkdir -p "$V/Library/LaunchDaemons" "$V/usr/local/setup" &&
    curl -sf --max-time 30 "$H/first.sh" -o "$V/usr/local/setup/first.sh" &&
    curl -sf --max-time 30 "$H/first.plist" -o "$V/Library/LaunchDaemons/local.setup.first.plist" &&
    chmod 755 "$V/usr/local/setup/first.sh" &&
    chown -R 0:0 "$V/usr/local/setup" "$V/Library/LaunchDaemons/local.setup.first.plist" &&
    chmod 644 "$V/Library/LaunchDaemons/local.setup.first.plist" &&
    ls -la "$V/usr/local/setup" "$V/Library/LaunchDaemons" "$V/private/var/db/.AppleSetupDone" &&
    sync && sleep 3 && echo "done"
}
write_all 2>&1 | say written
shutdown -h now
