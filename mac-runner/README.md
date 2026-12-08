# mac-runner

Runs the macOS jobs of an organization's workflows in throwaway virtual
machines on a Mac the organization owns, so they do not wait in the queue for
a GitHub-hosted macOS runner. When the Mac is off, busy or switched off here,
the same jobs go to a GitHub-hosted runner as before.

## How a job runs

1. `runner.py serve` keeps one or two slots. Each slot clones the runner
   image with [Tart](https://tart.run), boots the copy without a window, and
   asks GitHub for a just-in-time runner: a registration that takes one job
   and is then forgotten.
2. While a copy waits for a job, the controller writes the time into the
   organization variable `MAC_RUNNER_SEEN` once a minute.
3. A workflow's first job uses the `pick-mac` action. A heartbeat younger than
   three minutes sends the run's macOS jobs to the label `whuppi-vm`; an older
   one, zero or none sends them to the hosted label.
4. The job runs inside the copy. When it ends, the copy is deleted. Nothing of
   one job reaches the next.

## What a job can reach

- No folder of the Mac is shared with the VM.
- The VM's network goes through Softnet with every private address range
  blocked: a job reaches the internet, and neither the Mac nor its local
  network. The image uses public DNS servers, since the VM's default resolver
  is the Mac. The self-test workflow fails when any of these is reachable.
- The GitHub token stays on the Mac, in the `gh` CLI. A VM only ever receives
  the single-use registration of its own job.
- Outside contributors' workflow runs need approval in the organization's
  settings. Keep it that way: a workflow file decides where its jobs run.

## Set up once

On an Apple Silicon Mac, with the `gh` CLI signed in as an owner of the
organization (the `admin:org` scope):

```sh
brew trust openai/tools && brew install openai/tools/tart
tart clone ghcr.io/cirruslabs/macos-tahoe-base:latest whuppi-base   # 25 GB download
```

**Softnet as root.** Softnet needs root and raises itself with `sudo`. Give it
a root-owned copy and allow only that path, so nothing a user can write runs
as root:

```sh
sudo mkdir -p /usr/local/whuppi/bin
sudo cp "$(brew --prefix)/bin/softnet" /usr/local/whuppi/bin/softnet
sudo chown -R root:wheel /usr/local/whuppi && sudo chmod 755 /usr/local/whuppi/bin/softnet
echo "$USER ALL=(root) NOPASSWD: /usr/local/whuppi/bin/softnet" | sudo tee /etc/sudoers.d/whuppi-softnet
sudo chmod 440 /etc/sudoers.d/whuppi-softnet
```

Copy it again after `brew upgrade` moves Softnet to a new version.

**On GitHub**, once: the organization's default runner group must allow
public repositories when the repositories are public
(`gh api -X PATCH orgs/<org>/actions/runner-groups/1 -F allows_public_repositories=true -f name=Default`),
and fork pull request workflows should need approval for all outside
contributors.

**The image:**

```sh
python3 mac-runner/runner.py prepare
```

It clones `whuppi-base` to `whuppi-runner`, installs the Actions runner inside
after checking the SHA-256 its release publishes, and sets the DNS servers.
`prepare --replace` builds it again: after a new runner version (GitHub
refuses runners that are too old), a new base image, or to add a tool every
job needs.

## Commands

| Command | Does |
|---|---|
| `runner.py serve [--slots 1\|2] [--cpu N] [--memory-mb N]` | takes jobs until `off`; keeps the Mac awake meanwhile. Two slots is the limit macOS sets for macOS VMs. Defaults: 2 slots, 5 CPUs and 12 GB each |
| `runner.py off` | no new job is taken, waiting VMs go, a running job finishes |
| `runner.py status` | whether it serves, the heartbeat's age, the registered runners, the local VMs, the image |
| `runner.py clean` | removes job VMs and runner registrations a crashed `serve` left; never an image |
| `runner.py --org <name> …` | another organization than `whuppi` (or `MAC_RUNNER_ORG`) |

State and the log are in `~/.whuppi-mac-runner/`. Tart keeps images and VMs in
`~/.tart/`.

## In a workflow

```yaml
jobs:
  inputs:
    runs-on: ubuntu-24.04
    outputs:
      mac: ${{ steps.mac.outputs.runs-on }}
    steps:
      - id: mac
        uses: whuppi/ci/actions/pick-mac@<version>
        with:
          seen: ${{ vars.MAC_RUNNER_SEEN }}

  test:
    needs: inputs
    runs-on: ${{ startsWith(matrix.runner, 'macos') && fromJSON(needs.inputs.outputs.mac) || matrix.runner }}
```

The pick is made once, when the run starts. A run that picked the Mac waits
for it even when it is switched off a minute later: before `off`, look at
`status` and at the queued runs, and send a job nobody will take to a hosted
runner by running its workflow again once the heartbeat is stale.

## The self-test

`.github/workflows/mac-runner-selftest.yml` runs the pick, one job on the
picked runner, and, on the Mac, the network limits. Run it by hand after the
image, Tart, Softnet or the controller changes.

## What a job does not get

The image is a base macOS with the command line tools and Homebrew, not
GitHub's runner image: a tool a job needs is installed by the job (as the
`capabilities` actions do) or added to the image in `prepare`. Xcode is not in
it; `macos-tahoe-xcode` is the base image for jobs that need it.

## Remove it

`runner.py off`, then `runner.py clean`; `tart delete whuppi-runner
whuppi-base` and `tart prune`; `sudo rm -r /usr/local/whuppi
/etc/sudoers.d/whuppi-softnet`; `brew uninstall tart softnet`; delete the
organization variable `MAC_RUNNER_SEEN`; set the runner group back to not
allowing public repositories. Workflows that use `pick-mac` keep working:
without a heartbeat every job goes to a hosted runner.
