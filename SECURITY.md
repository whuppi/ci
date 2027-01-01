# Security Policy

## Reporting a vulnerability

Report privately via [GitHub Security Advisories](https://github.com/whuppi/ci/security/advisories/new). Do not open a public issue.

## What's in scope

This repo IS supply chain — every whuppi package's CI runs code from here. Valid reports:

- **Pinned-binary supply chain** — every binary a capability downloads is verified against a sha256 pin through `tool/fetch_verified.sh`, which refuses a missing or mismatched hash: fvm, the Dart SDK, Chrome and ChromeDriver (and the floor Chrome from the Chromium snapshots), Firefox and geckodriver, Firefox for Android, the Android command-line tools, rustup-init, oras, cloudflared, the tools of the workflow lint, and the `linux-vm` disk image. The pins live in `tool/versions.env` and, for a package's floors, in the package's own pin file. A way to run an unverified binary through these paths, or to write `versions.env` outside `set_kv`'s validation, is a valid report.

- **Release stamping integrity** — `self-release.yml` cuts tags from detached stamped commits. A way to make a repository's pinned `@vX.Y.Z` ref resolve to content other than that stamped commit, or to leak a stamped ref back onto `main`, is a valid report.

- **Privileged reusable workflows** — `triage.yml`, `retry.yml`, `absorbed-failures.yml` and `unattended-failures.yml` run under privileged triggers in repositories (`pull_request_target`, `workflow_run`), and `labels.yml` and `registry-cache-prune.yml` write to the repository. They are hardened to the workflow-security doctrine: no PR checkout, fork-controlled data flows through `env:` only, least-privilege per-job tokens, owner-guarded. A bypass — fork data reaching a shell inline, a write the guards don't cover — is a valid report.

- **Release-tree pollution** — a way to get shared-CI files (a `.ci-tool` checkout, action-cache content) into a repository's stamped release tag or pub.dev tarball.

- **The tool wrapper** — `tool/ci_tool.sh` fetches the tree of the release a package's workflows pin into `.ci-tool/`, and refuses `main`. A way to make it run a tree from a ref the package did not pin is a valid report.

- **The registry cache** — `capabilities/registry-cache` keeps cache archives in the repository's own public package, and saves only from a protected ref; a restore uses no credential and refuses an archive with a member outside the paths of its cache. A registry has no scope per branch, so whoever can push a branch and give its workflow `packages: write` can write the package: grant that permission to no job that a pull request starts, and set `cache: off` on the rows of a release. A way for a pull request's run to write through the capability, or for an archive to write outside its paths, is a valid report.

- **The Mac runner** — `mac-runner/runner.py` runs a pull request's macOS jobs in a throwaway virtual machine on a Mac the organization owns, one job per machine, with a just-in-time runner registration. Softnet keeps the machine off the Mac and the local network; it reaches the internet only. A way for a job to reach the Mac, the local network or a later job's machine, or to run a job from a fork without the organization's approval setting, is a valid report.

## What's NOT in scope

- **Compromise of a third-party action we pin** — every third-party action is SHA-pinned and bumped by Dependabot with a 7-day cooldown; a vulnerability in the action itself goes to that action's maintainers.
- **A repository mis-granting permissions in its caller stubs** — caller-side configuration is the repository's; the reusable jobs declare least privilege regardless.
- **Failures of the gates** (a flaky retry, a missed lint) — bugs, not vulnerabilities. Report as [regular issues](https://github.com/whuppi/ci/issues).

## Operational notes (known, accepted)

Conscious trade-offs, documented so they aren't mistaken for oversights:

- **Some pinned hashes are self-computed, not upstream-published.** fvm and Chrome for Testing publish no digests, so their `versions.env` sha256 pins come from the assets we first downloaded. The pins still catch any later swap (`self-upgrade.yml` re-hashes daily via `verify-pinned`; `checks.yml` HEADs them on every PR), but the first download defines trust — inherent to the first-to-download problem, not closable without upstream digests.
- **First-party refs are tag-pinned, not SHA-pinned.** `whuppi/ci/*` refs use `@vX.Y.Z` (repositories) / `@main` (internal, stamped at release) under a zizmor `ref-pin` policy. Tags here are cut only by `self-release.yml` from reviewed merges; moving a tag would require write access to this repo, which is the same trust boundary as the SHA.
- **CI runs Chrome with `--no-sandbox` where repositories configure it** — standard for ephemeral CI runners loading only the trusted example app.
- **`debug-ssh` opens an inbound tunnel to a runner.** Key-only auth restricted to the triggering user's GitHub keys, tokens stripped from the session env, ephemeral runner — but do not use it on workflows triggered by untrusted fork PRs (its header says the same).

## Response

Valid reports are fixed and shipped as patch releases; repositories pick them up through their grouped Dependabot PR.
