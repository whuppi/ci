# The package the checks' rows run in. It has no code of its own: every make
# target a row names is one of this repository's own checks, run in its
# checkout (the folder ci beside this file). The report of check-row is written
# here, so a row inside linux-vm carries it back with test-results.
check-%:
	$(MAKE) -C ci $@ PACKAGE_ROOT=$(CURDIR) MAKE_TARGET_REPORT=$(CURDIR)/test-results/report.txt SDK_FLOOR_PINS=$(CURDIR)/tool/versions.env CHROME_FLOOR_PINS=$(CURDIR)/tool/versions.env FIREFOX_FLOOR_PINS=$(CURDIR)/tool/versions.env

# A whuppi/ci tool through this package's own tool/ci_tool.sh. The checks' row
# that runs it proves the wrapper takes the action's tree (CI_TOOL_ROOT) and fetches
# nothing. The tool is check_tracked.sh, which needs only bash, git and coreutils on
# every system the row runs on: the row proves the wrapper, not the tool's findings.
# It is an explicit rule, so check-% does not hand it to ci.
ci-tool:
	bash tool/ci_tool.sh tool/ci/check_tracked.sh

check-ci-tool:
	$(MAKE) ci-tool

# The one target a row's artifact-cache step builds: it writes the file that step's
# ready-files input names, so a job can tell that the build ran.
.PHONY: artifact

artifact:
	mkdir -p out
	echo built > out/artifact.txt
