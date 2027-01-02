# shellcheck shell=bash
# The time limits the ios-simulator scripts share: how long a short simctl or
# disk command may run, how long a device may take to boot, and how long the booted
# device may take to load its first page. Each script that needs one sources this
# file beside it; every other limit of a script is declared in its own block.
#
# The boot's limit is 1.3 times the slowest boot of a runtime on a hosted image
# that runs it: 374 seconds, iOS 26.4.1 on macos-26 (the row `iOS 26.4`, job
# 154669077833). The slowest of the others were 149 seconds for iOS 15.4 and 154
# for iOS 27.1, and a boot that never ended stood at "Waiting on BackBoard".
#
# A boot that hangs is told from a slow one by what bootstatus says: it prints a line
# for each change. In 141 boots that ended well on hosted Macs the longest silence was 103
# seconds, and at "Waiting on BackBoard" 7. Two first boots of iOS 26.0 stood at that
# line until the boot's limit, on a Mac whose load had fallen to 5, and the next device on
# the same runtime was up in 93 and 88 seconds. The limit is a little over twice 103.
#
# The page's limit: a hosted Mac still refused every address five and a half
# minutes after bootstatus had ended. The limit is near twice that, and a
# device that is ready sooner is waited for no longer than it needs.
#
# IOS_SIMULATOR_SCALE multiplies every limit of the script that sources this file, its own
# ones too: a Mac that is emulated needs several times as long. It is 1 when unset.
: "${IOS_SIMULATOR_COMMAND_LIMIT:=120}"   # seconds a short simctl or disk command may run
: "${IOS_SIMULATOR_CACHE_LIMIT:=600}"     # seconds the shared cache of a runtime may take
: "${IOS_SIMULATOR_BOOT_LIMIT:=490}"      # seconds a device may take to boot
: "${IOS_SIMULATOR_STILL_LIMIT:=210}"     # seconds a boot may say nothing new
: "${IOS_SIMULATOR_PAGE_LIMIT:=600}"      # seconds the booted device may take to load a page in Safari
: "${IOS_SIMULATOR_PAGE_PAUSE:=1}"        # seconds between looks for the page
: "${IOS_SIMULATOR_UNLOCK_LIMIT:=60}"     # seconds a booted device may stay locked before it is booted again
: "${IOS_SIMULATOR_UNLOCK_PAUSE:=5}"      # seconds between looks at the lock
: "${IOS_SIMULATOR_ACCOUNT_LIMIT:=60}"    # seconds the log of a device that did not boot may take to read
if [ "${IOS_SIMULATOR_SCALE:-1}" != 1 ]; then
  for limit_name in ${!IOS_SIMULATOR_@}; do
    case "$limit_name" in
      *_LIMIT) printf -v "$limit_name" '%s' "$(awk -v l="${!limit_name}" -v s="$IOS_SIMULATOR_SCALE" 'BEGIN { print l * s }')" ;;
    esac
  done
fi
