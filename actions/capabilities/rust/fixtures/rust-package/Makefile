# The one target self-check's prebuilt step builds: it writes the file that the
# step's ready-files input names, so a job can tell that the build ran.
.PHONY: artifact

artifact:
	mkdir -p out
	echo built > out/artifact.txt
