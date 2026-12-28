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
# The page's limit: a hosted Mac still refused every address five and a half
# minutes after bootstatus had ended. The limit is near twice that, and a
# device that is ready sooner is waited for no longer than it needs.
: "${IOS_SIMULATOR_COMMAND_LIMIT:=120}"   # seconds a short simctl or disk command may run
: "${IOS_SIMULATOR_BOOT_LIMIT:=490}"      # seconds a device may take to boot
: "${IOS_SIMULATOR_PAGE_LIMIT:=600}"      # seconds the booted device may take to load a page in Safari
: "${IOS_SIMULATOR_PAGE_PAUSE:=1}"        # seconds between looks for the page
