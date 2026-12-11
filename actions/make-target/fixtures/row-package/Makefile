# The package self-check's rows run in. It has no code of its own: every make
# target a row names is one of this repository's own checks, run in its
# checkout (the folder ci beside this file). The report of check-row is written
# here, so a row inside linux-vm carries it back with test-results.
check-%:
	$(MAKE) -C ci $@ MAKE_TARGET_REPORT=$(CURDIR)/test-results/report.txt SDK_FLOOR_PINS=$(CURDIR)/tool/versions.env CHROME_FLOOR_PINS=$(CURDIR)/tool/versions.env FIREFOX_FLOOR_PINS=$(CURDIR)/tool/versions.env
