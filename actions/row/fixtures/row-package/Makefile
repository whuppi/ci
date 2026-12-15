# The package self-check's rows run in. It has no code of its own: every make
# target a row names is one of this repository's own checks, run in its
# checkout (the folder ci beside this file). The report of check-row is written
# here, so a row inside linux-vm carries it back with test-results.
check-%:
	$(MAKE) -C ci $@ PACKAGE_ROOT=$(CURDIR) MAKE_TARGET_REPORT=$(CURDIR)/test-results/report.txt SDK_FLOOR_PINS=$(CURDIR)/tool/versions.env CHROME_FLOOR_PINS=$(CURDIR)/tool/versions.env FIREFOX_FLOOR_PINS=$(CURDIR)/tool/versions.env

# A whuppi/ci tool through this package's own tool/ci_tool.sh. The self-check row
# that runs it proves the wrapper takes the action's tree (CI_TOOL_ROOT) and fetches
# nothing. It is an explicit rule, so check-% does not hand it to ci.
lint-shell:
	bash tool/ci_tool.sh tool/lint_shell.sh

check-lint-shell:
	$(MAKE) lint-shell

# The one target a row's artifact-cache step builds: it writes the file that step's
# ready-files input names, so a job can tell that the build ran.
.PHONY: artifact

artifact:
	mkdir -p out
	echo built > out/artifact.txt
