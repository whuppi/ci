Supply-chain pin bump. Review the recomputed hashes in the diff:

- **Pinned tools and binaries in `tool/versions.env`**: each sha256 was
  recomputed from the upstream release asset, and `fetch_verified` checks it
  again on every build. The diff shows which pins moved.

Every repository of whuppi/ci uses these pins. The pins that were already there
were hashed again before this bump, so a file that changed under an unchanged
version stops the job. A workflow opened this pull request, so no run starts by
itself: close and reopen it to start its run. Merge once checks is green; the release that follows
reaches repositories through their grouped Dependabot pull request.

_Opened by self-upgrade.yml_
