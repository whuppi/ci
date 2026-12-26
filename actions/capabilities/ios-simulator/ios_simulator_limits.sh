# shellcheck shell=bash
# The time limits the ios-simulator scripts share: how long a short simctl or
# disk command may run, and how long the booted device may take to load its first
# page. install_runtime.sh, boot_runtimes.sh and prove_safari_page.sh source this
# file beside them; every other limit of a script is declared in its own block.
#
# The page's limit: a hosted Mac still refused every address five and a half
# minutes after bootstatus had ended. The limit is near twice that, and a
# device that is ready sooner is waited for no longer than it needs.
: "${IOS_SIMULATOR_COMMAND_LIMIT:=120}"   # seconds a short simctl or disk command may run
: "${IOS_SIMULATOR_PAGE_LIMIT:=600}"      # seconds the booted device may take to load a page in Safari
: "${IOS_SIMULATOR_PAGE_PAUSE:=1}"        # seconds between looks for the page
