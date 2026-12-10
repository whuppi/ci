# Capability Roadmap

What the shared CI covers, what's deliberately consumer-side, and what's
planned. Statuses: **DONE** · **PLANNED** · **WONT_DO** (with reason).

---

## Reusable workflows

| Capability | Status | Notes |
|---|---|---|
| PR quality gates (title, promotion, changelog, workflow+shell lint) | DONE | `pr-checks.yml`; consumer commit-types override wins over the shared list |
| Issue/PR triage (label, assign, revoke ready-to-test, dependabot notice) | DONE | `triage.yml`; owner-guarded privileged jobs |
| Resolved-issue lifecycle | DONE | `auto-close.yml` |
| Label sync to `labels.json` | DONE | `labels.yml` |
| One auto-retry of failed runs | DONE | `retry.yml` |
| A record of every failure the retry absorbed | DONE | `absorbed-failures.yml` + `tool/ci/absorbed_failures.sh`: weekly, from the Actions API, one `ci-absorbed-failure` issue per repo; never part of the privileged retry |
| Consumer Flutter-SDK + lockfile refresh PRs | DONE | `upgrade-check.yml`; `upgrade-sdk` / `upgrade-locks` labels |
| Package release: gate → discover → git-note → publish | DONE | `release.yml`, built on `release-tool`; no-binary packages only |
| Compile/upload jobs for binary-shipping packages | WONT_DO | Reusable workflows can't interleave caller jobs between callee jobs; a binary shipper authors its own workflow around the same `release-tool` steps (pdf_manipulator is the reference) |

## Composite actions

| Capability | Status | Notes |
|---|---|---|
| make-target orchestrator + capability provisioning | DONE | fvm always; java/chrome/firefox/safari/displays/linux-packages/hw-accel/caches/emulator/simulator/free-disk on demand |
| Safari for a test run | DONE | `capabilities/safari`: macOS only; switches remote automation on (`safaridriver --enable`), which a test program that drives Safari through `safaridriver` needs, and prints the versions |
| Firefox for a test run | DONE | `capabilities/firefox`: the image's own Firefox, with `navigator.storage.persist()`'s prompt answered through a policy file, so a test of it ends. No pinned build yet: the version is the runner image's |
| apt installs that leave a slow mirror | DONE | `tool/ci/apt_install.sh`, behind `linux-packages`, `headless-display` and `debug-ssh`: a time limit on the index and on the download, then the next mirror of the runner's list |
| iOS launch that loses Flutter's VM-service line | DONE | `ios-simulator/launch_watchdog.sh`, named by the `ios-simulator` capability's output and applied by `make-target`: a launch that sits at "Waiting for VM Service port" for 120 seconds is ended and started again, twice at most; a run that ends by itself is never retried |
| Android emulator with teardown watchdog + JSON reconciler | DONE | `report-json` input, default `test-results/int-android.json` |
| Shared release script runner | DONE | `release-tool` — action-cache execution, Dependabot-bumpable |
| Full-test row gating | DONE | `matrix-filter` |
| SSH debugging tunnel | DONE | `debug-ssh` (bore, key-only) |
| GHCR-backed cache (`oci-cache`) + retention | DONE | pinned `oras`; `backend: ghcr` on gradle-cache / fvm / android-emulator; `oci-cache-prune.yml`. Free + uncapped for public repos — the way past the 10 GB Actions-cache quota without paying |
| Cache save gating + PR cache cleanup | DONE | `cache-save` on make-target (forwarded to gradle/pods/xcode/AVD caches); `cache-cleanup.yml` on `pull_request: closed`. PR refs read the default branch's warm caches and write nothing; the default branch is the one warm source |
| Rust / WASM build capabilities in shared make-target | PLANNED | Deferred — pdf's fork keeps rust/wasm-build/wasm-cache local until a 2nd Rust package makes Rust a shared concern; folds into make-target then (deleting the fork), gated on a green macos-intel matrix (a delegating-wrapper attempt regressed that runner). See ARCHITECTURE's decided boundary calls. |

## Supply chain + release model

| Capability | Status | Notes |
|---|---|---|
| Pinned, sha256-verified tool downloads | DONE | `versions.env` + `fetch_verified.sh`; single-writer `set_kv` |
| Daily pin radar with repoint alarm | DONE | `self-upgrade.yml` |
| Immutable versioned releases with internal-ref stamping | DONE | `self-release.yml` (auto) runs the shared `release.sh` + the `release_stamp_tree` hook (`release_hooks.sh`); `make release` manual fallback; guarded by self-check |
| Grouped consumer upgrade PRs | DONE | each consumer's Dependabot `whuppi-ci` group (pattern `whuppi/ci*`) |
| Canonical git hooks + commit-types, stamped to consumers | DONE | `hooks/` + the workspace stamp-hooks script |
| Stamped gates, drift-guarded to consumers | DONE | `tool/*.sh` in `stamped-files.txt` (`analyze_core`, `lint_shell`, `platforms_gate`, `verify_web_gate`, `verify_web_gate_dart`, `upgrade_pana`, `check_changelog_shape`); pr-checks fails a consumer whose stamped copy drifts from the pinned version |
| Dual-compiler web gate (dart2js + dart2wasm) | DONE | `verify_web_gate.sh`; a consumer's `verify-web` compiles the example under both, so a wasm-only break (non-exhaustive JSAny switch, unsound interop `as`) fails at PR time — pana's wasm tag is an import heuristic, not a compile |
| Org-level community defaults | DONE | `whuppi/.github` holds the code of conduct, accessibility page, contributing guide and issue and pull request templates; a repo with its own file keeps it |
| Moving major tag (`@v1`) | WONT_DO | A moving tag updates every consumer at once, untested — the exact failure the versioned model exists to prevent |

## Planned

| Capability | Status | Notes |
|---|---|---|
| Shared pana platform-gate | PLANNED | pdf (`tool/platforms.sh`) and device_io (`tool/check_platforms.dart`) implement the same six-platform gate differently; standardize when the next package needs one |
| AGENTS.md placeholder data freshness check | PLANNED | The workspace stamper's per-repo data can go stale against a repo's committed AGENTS.md (observed and fixed for pdf_manipulator + slopfairy); a mechanical drift check — dry-run the stamper, fail on "would stamp" — would catch the next one |
