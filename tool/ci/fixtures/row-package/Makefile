# The one target self-check's make-target jobs run: it records the kernel, the C
# library, a JDK, a display and the kvm device when the machine has them, the
# Dart SDK that fvm gives and the PROBE argument, so a job can
# tell where the target ran and with what.
.PHONY: probe

probe:
	mkdir -p test-results
	uname -r > test-results/probe.txt
	if command -v ldd >/dev/null 2>&1; then ldd --version 2>&1 | sed -n 1p >> test-results/probe.txt; fi
	if command -v java >/dev/null 2>&1; then echo "java=present" >> test-results/probe.txt; java -version >> test-results/probe.txt 2>&1; fi
	if [ -n "$${DISPLAY:-}" ]; then echo "display=set" >> test-results/probe.txt; fi
	if [ -w /dev/kvm ]; then echo "kvm=writable" >> test-results/probe.txt; fi
	status=0; fvm dart --version >> test-results/probe.txt 2>&1 || status=$$?; echo "PROBE=$(PROBE)" >> test-results/probe.txt; cat test-results/probe.txt; exit $$status
