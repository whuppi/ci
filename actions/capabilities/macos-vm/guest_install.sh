#!/bin/sh
# Runs in the recovery system's terminal: erases the empty disk and installs macOS on it.
#
# The disk is found by its size, 85.9 GB, which is fetch_recovery.sh's 80G as macOS
# prints it. What happens is posted to the web server on the host (serve_guest.py).
H=http://10.0.2.2:8000
say() { curl -s --max-time 30 --data-binary @- "$H/$1" > /dev/null; }

D=
for d in 0 1 2 3 4 5; do
  if diskutil info "disk$d" 2>/dev/null | grep '85.9 GB' > /dev/null; then D="disk$d"; break; fi
done
if [ -z "$D" ]; then diskutil list 2>&1 | say nodisk; exit 1; fi
diskutil eraseDisk APFS Mac GPT "$D" 2>&1 | say erase
"/Install macOS Sequoia.app/Contents/Resources/startosinstall" --agreetolicense --volume /Volumes/Mac < /dev/null > /tmp/i.log 2>&1 &
P=$!
while kill -0 "$P" 2>/dev/null; do
  sleep 60
  (tail -c 60 /tmp/i.log; echo; tail -4 /var/log/install.log) 2>&1 | say progress
done
(tail -c 600 /tmp/i.log; tail -60 /var/log/install.log) 2>&1 | say end
