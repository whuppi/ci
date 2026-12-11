# The targets self-check's make-target jobs run. report records the kernel, the C
# library, a JDK, a display and the kvm device when the machine has them, the
# Dart SDK that fvm gives and the REPORT argument, so a job can
# tell where the target ran and with what.
.PHONY: report firefox-version

# Records the version of the Firefox the row asked for (firefox: true), so a
# job can tell which build ran where the target ran.
firefox-version:
	mkdir -p test-results
	"$${FIREFOX_EXECUTABLE:?no FIREFOX_EXECUTABLE}" --version > test-results/firefox-version.txt
	cat test-results/firefox-version.txt

report:
	mkdir -p test-results
	uname -r > test-results/report.txt
	if command -v ldd >/dev/null 2>&1; then ldd --version 2>&1 | sed -n 1p >> test-results/report.txt; fi
	if command -v java >/dev/null 2>&1; then echo "java=present" >> test-results/report.txt; java -version >> test-results/report.txt 2>&1; fi
	if [ -n "$${DISPLAY:-}" ]; then echo "display=set" >> test-results/report.txt; fi
	if [ -w /dev/kvm ]; then echo "kvm=writable" >> test-results/report.txt; fi
	status=0; fvm dart --version >> test-results/report.txt 2>&1 || status=$$?; echo "REPORT=$(REPORT)" >> test-results/report.txt; cat test-results/report.txt; exit $$status

# A check of this repository itself: the row's make target is one of the
# repository's own, run in its checkout (the folder ci beside this file).
check-%:
	$(MAKE) -C ci $@
