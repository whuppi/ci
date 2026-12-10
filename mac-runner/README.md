# mac-runner

Runs the macOS jobs of an organization's workflows in throwaway virtual
machines on a Mac the organization owns, so they do not wait in the queue for
a GitHub-hosted macOS runner. When the Mac is off, busy or switched off here,
the same jobs go to a GitHub-hosted runner as before.

## How a job runs

1. `runner.py serve` keeps no VM while no job waits. It asks GitHub for
   queued jobs that carry its label, in the repositories that have an open
   pull request and in the watched ones: every 20 seconds where a run is
   active, once a minute elsewhere. For a job it finds, a slot (one or two)
   clones the runner image with [Tart](https://tart.run), boots the copy
   without a window, which takes about a minute, and asks GitHub for a
   just-in-time runner: a registration that takes one job and is then
   forgotten. A copy whose runners are all seen idle for two minutes, with no
   job queued for them, is deleted; while GitHub does not answer, no copy is
   deleted.
2. Once a minute, while a slot is free and the host has room for a VM, the
   controller writes the time into the organization variable
   `OWN_RUNNER_<NAME>`: when, the runners' labels, and the hosted labels it
   stands in for.
3. A workflow's first job uses the `resolve-runners` action. For each hosted
   label a heartbeat younger than three minutes names, jobs go to this
   machine's runners; every other label, and every label when the heartbeat
   is old, zero or absent, stays on its hosted runner.
4. The job runs inside the copy. When it ends, the copy is deleted. Nothing of
   one job reaches the next.

## When the Mac has room

The heartbeat is written only while all three hold:

- the kernel reports normal memory pressure;
- the free share of memory, minus what one VM takes, is still at least
  `--keep-free-percent` of the Mac's memory (default 15);
- the load average plus the VM's CPUs does not pass the Mac's core count.

A VM is counted at its whole memory because it takes it: a VM given 6,144 MB
held 6,168 MB of the Mac's memory within a minute of its boot, after one
forty-second job, and macOS gives none of it back until the VM is deleted.

`runner.py status` prints `room: yes` or `room: no` with the reason. A job
already sent here is served even when the room has gone since, and the log
says so.

## Moving a run to a hosted runner

A rerun of a run keeps the runners it resolved. To move a pull request's run
to hosted runners, add the label `hosted-runners`, then remove and add
`ready-to-test` again: that starts a new run, which resolves again.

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
| `runner.py serve [--slots 1\|2] [--cpu N] [--memory-mb N]` | takes jobs until `off`; keeps the Mac awake only while a VM exists. Two slots is the limit macOS sets for macOS VMs. Defaults: 2 slots, 5 CPUs and 12 GB each |
| `… serve --runners-per-vm N` | N runners share each VM, so up to 2 × N jobs at once. Their jobs share the VM's disk, `/tmp`, ports and CPU: use it for light jobs of one repository, and give the VM more CPUs and memory. The VM is deleted when every runner has run a job, or two minutes after the last job when the others stayed idle |
| `… serve --keep-free-percent N` | the share of the Mac's memory that must stay free after a VM takes its own; no heartbeat is written below it. Default 15 |
| `… serve --watch REPO…` | repositories asked for queued jobs even without an open pull request. Default `ci`, where the self-test runs |
| `runner.py --name <name> --stands-in-for <label>… serve` | the machine's name (its variable is `OWN_RUNNER_<NAME>`) and the hosted labels its runners replace |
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
      runners: ${{ steps.runners.outputs.runners }}
    steps:
      - id: runners
        uses: whuppi/ci/actions/resolve-runners@<version>
        with:
          variables: ${{ toJSON(vars) }}

  test:
    needs: inputs
    runs-on: ${{ fromJSON(needs.inputs.outputs.runners)[matrix.runner] }}
```

A workflow keeps naming hosted labels, in its matrix rows or its `runner`
input; the lookup answers with the label itself or with an own machine's
labels. A label the workflow uses that is not in the action's default list is
added through its `labels` input, or the lookup finds nothing for it.

Only a pull request's run uses an own machine. A push, a schedule and a
manual run always resolve to hosted runners: they are the runs that write the
caches hosted runners read and that show what only a hosted image shows. A
pull request that carries the label `hosted-runners` stays on hosted runners
too, for debugging them or for comparing the two. A pull request from a fork
stays on hosted runners as well, since it runs the fork's code; the action
compares the head repository with the workflow's own. The action's `own`
input overrides all of these.

A machine stands in only for the hosted labels it was started with
(`--stands-in-for`, default `macos-15`). An Apple Silicon Mac cannot run an
Intel macOS guest, so it never names `macos-15-intel`; those rows stay hosted.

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
organization variable `OWN_RUNNER_<NAME>`; set the runner group back to not
allowing public repositories. Workflows that use `resolve-runners` keep working:
without a heartbeat every job goes to a hosted runner.
