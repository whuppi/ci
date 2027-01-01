# mac-runner

A controller that runs the macOS jobs of your GitHub organization in throwaway virtual machines on a Mac you own, so they do not wait in the queue for a GitHub-hosted macOS runner. When the Mac is off, busy or switched off with `off`, the same jobs go to a GitHub-hosted runner as before. It is one Python file, `mac-runner/runner.py`, with no dependencies beyond the tools below.

The controller carries no owner's name: the label, the images, the state folder and the network folder all say `mac-runner` or `mac`, the organization is named by `--org`, and it serves any organization you own.

## What you need

- A Mac with Apple Silicon. It cannot run an Intel macOS guest, so it never stands in for `macos-15-intel`.
- A GitHub **organization** you own. The controller calls the organization's API (`/orgs/<org>/…`); a personal account is not served yet.
- The `gh` CLI signed in as an owner of the organization, with the `admin:org` scope.
- [Tart](https://tart.run) and its Softnet network filter, for the virtual machines, about 25 GB of disk for the base image, and Python 3.
- `sudo` on the Mac, once, to install Softnet.

## How it works

1. `runner.py serve` keeps no VM while no job waits. It asks GitHub for queued jobs that carry its label, in the repositories that have an open pull request and in the watched ones: every 20 seconds where a run is active, once a minute elsewhere. For a job it finds, a slot (one or two) clones the runner image with Tart, boots the copy without a window, which takes about a minute, and asks GitHub for a just-in-time runner: a registration that takes one job and is then forgotten. A copy whose runners are all seen idle for two minutes, with no job queued for them, is deleted; while GitHub does not answer, no copy is deleted.
2. Once a minute, while a slot is free and the host has room for a VM, the controller writes the time into the organization variable `OWN_RUNNER_<NAME>`: when, the runners' labels, and the hosted labels it stands in for.
3. A workflow's first job uses the `actions/plan` action and reads its `runners` output. For each hosted label a heartbeat younger than three minutes names, jobs go to this machine's runners. Every other label, and every label when the heartbeat is old, zero or absent, stays on its hosted runner.
4. The job runs inside the copy. When it ends, the copy is deleted. Nothing of one job reaches the next.

## Set it up

### 1. Install Tart and the base image

```sh
brew trust openai/tools && brew install openai/tools/tart
tart clone ghcr.io/cirruslabs/macos-tahoe-base:latest mac-runner-base   # 25 GB download
```

The name `mac-runner-base` is the default of `runner.py prepare --base`. Use another name if you like and pass it to `prepare`.

### 2. Install Softnet as root

Softnet needs root and raises itself with `sudo`. Give it a root-owned copy and allow only that path, so nothing a user can write runs as root:

```sh
sudo mkdir -p /usr/local/mac-runner/bin
sudo cp "$(brew --prefix)/bin/softnet" /usr/local/mac-runner/bin/softnet
sudo chown -R root:wheel /usr/local/mac-runner && sudo chmod 755 /usr/local/mac-runner/bin/softnet
echo "$USER ALL=(root) NOPASSWD: /usr/local/mac-runner/bin/softnet" | sudo tee /etc/sudoers.d/mac-runner-softnet
sudo chmod 440 /etc/sudoers.d/mac-runner-softnet
```

The folder `/usr/local/mac-runner/bin` is fixed in `runner.py` (`SOFTNET_DIR`); the sudoers file name is free. Copy Softnet again after `brew upgrade` moves it to a new version.

### 3. Set up GitHub, once

The organization's default runner group must allow public repositories when the repositories are public, and fork pull request workflows should need approval for all outside contributors:

```sh
gh api -X PATCH orgs/<org>/actions/runner-groups/1 -F allows_public_repositories=true -f name=Default
```

Runners join the organization's default runner group.

Then list the people whose pull requests the machine may run, as a JSON list of GitHub logins:

```sh
gh variable set OWN_RUNNER_AUTHORS --org <org> --visibility all --body '["<login>"]'
```

Without this variable, or with one that is not such a list, every job stays on hosted runners.

### 4. Build the image

```sh
python3 mac-runner/runner.py prepare
```

It clones `mac-runner-base` to `mac-runner`, installs the Actions runner inside after checking the SHA-256 its release publishes, and sets the DNS servers. `prepare --replace` builds it again: after a new runner version (GitHub refuses runners that are too old), a new base image, or to add a tool every job needs. The image names are the defaults of `--base` and `--image`.

### 5. Start it

```sh
python3 mac-runner/runner.py --org <org> serve --watch <repo>
```

`--org` names your organization; it is required, with no default. `--watch` names repositories that are asked for queued jobs even without an open pull request; its default is `ci`, the repository of this controller's self-test, so a repository of that name in your organization is watched unless you pass your own list.

### 6. Use it in a workflow

```yaml
jobs:
  inputs:
    runs-on: ubuntu-24.04
    outputs:
      runners: ${{ steps.runners.outputs.runners }}
    steps:
      - id: runners
        uses: whuppi/ci/actions/plan@<version>
        with:
          variables: ${{ toJSON(vars) }}

  test:
    needs: inputs
    strategy:
      matrix:
        include:
          # Each row looks its runner up by a literal label, so a reader sees
          # which machine it asks for (a computed index is what zizmor's
          # obfuscation audit refuses).
          - runner: ${{ fromJSON(needs.inputs.outputs.runners)['macos-15'] }}
    runs-on: ${{ matrix.runner }}
```

The support tool writes this form into a package's generated rows jobs by itself.

`<version>` is a release tag of whuppi/ci. A workflow keeps naming hosted labels, in its rows or its `runner` input; the lookup answers with the label itself or with an own machine's labels. A label the workflow uses that is not in the action's default list is added through its `runner-labels` input, or the lookup finds nothing for it.

Only a pull request's run uses an own machine. A push, a schedule and a manual run always resolve to hosted runners: they are the runs that write the caches hosted runners read and that show what only a hosted image shows. A pull request that carries the label `hosted-runners` uses no own machine either, for debugging or for comparing; a row of a virtual Mac stays in it. A pull request from a fork stays on hosted runners as well, since it runs the fork's code; the action compares the head repository with the workflow's own. A branch of the repository itself can hold code from outside too, such as Dependabot's bump of a dependency, so both the pull request's author and the person whose push started the run must be in the organization variable `OWN_RUNNER_AUTHORS`. The action's `own` input overrides all of these.

A machine stands in only for the hosted labels it was started with (`--stands-in-for`, default `macos-15`). An Apple Silicon Mac never names `macos-15-intel`; those rows stay hosted.

The pick is made once, when the run starts. A run that picked the Mac waits for it even when it is switched off a minute later. Before `off`, look at `status` and at the queued runs, and send a job nobody will take to a hosted runner by running its workflow again once the heartbeat is stale.

### 7. Check it

`.github/workflows/mac-runner-selftest.yml` runs the pick, one job on the own Mac, and its network limits, and is red when no own Mac is free. It is a `workflow_dispatch` workflow of the whuppi/ci repository; to run it in your organization, copy it into a repository that also has the `actions/plan` action, and run it by hand after the image, Tart, Softnet or the controller changes.

## When the Mac has room

The heartbeat is written only while all three hold:

- the kernel reports normal memory pressure;
- the free share of memory, minus what one VM takes, is still at least `--keep-free-percent` of the Mac's memory (default 15);
- the load average plus the VM's CPUs does not pass the Mac's core count.

A VM is counted at its whole memory because it takes it: a VM given 6,144 MB held 6,168 MB of the Mac's memory within a minute of its boot, after one forty-second job, and macOS gives none of it back until the VM is deleted.

`runner.py status` prints `room: yes` or `room: no` with the reason. A job already sent here is served even when the room has gone since, and the log says so.

## What a job can reach

- No folder of the Mac is shared with the VM.
- The VM's network goes through Softnet with every private address range blocked: a job reaches the internet, and neither the Mac nor its local network. The image uses public DNS servers, since the VM's default resolver is the Mac. The self-test workflow fails when any of these is reachable.
- The GitHub token stays on the Mac, in the `gh` CLI. A VM only ever receives the single-use registration of its own job.
- Outside contributors' workflow runs need approval in the organization's settings. Keep it that way: a workflow file decides where its jobs run.

## What a job does not get

The image is a base macOS with the command line tools and Homebrew, not GitHub's runner image. A tool a job needs is installed by the job (as the `capabilities` actions do) or added to the image in `prepare`. Xcode is not in it; `macos-tahoe-xcode` is the base image for jobs that need it.

## Moving a run to a hosted runner

A rerun of a run keeps the runners it resolved. To take a pull request's run off an own machine, add the label `hosted-runners`. That starts a new run, which resolves again.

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
| `runner.py --org <name> …` | the organization served; required on every command except `prepare` |

State and the log are in `~/.mac-runner/`. Tart keeps images and VMs in `~/.tart/`.

## Names and defaults

| Where | Name |
|---|---|
| `--org` | required, no default |
| `prepare --base`, `--image` | defaults `mac-runner-base`, `mac-runner`; pass your names to every command if you choose others |
| Softnet folder | `/usr/local/mac-runner/bin`, fixed in `runner.py` |
| State folder | `~/.mac-runner/` |
| Runner label and VM prefix | `mac-vm`, `mac-job-`; workflows never write the label, the heartbeat carries it |
| Heartbeat variable | `OWN_RUNNER_<NAME>`, one per machine, written by the controller |
| People variable | `OWN_RUNNER_AUTHORS`, a JSON list of logins, set by hand; no list means nobody |
| `serve --watch` | default `ci`; pass your repositories |
| `actions/plan` | `whuppi/ci/actions/plan@<version>`, the action of this repository; it works for any owner |

## Remove it

1. `runner.py off`, then `runner.py clean`.
2. `tart delete mac-runner mac-runner-base`, then `tart prune`.
3. `sudo rm -r /usr/local/mac-runner /etc/sudoers.d/mac-runner-softnet`.
4. `brew uninstall tart softnet`.
5. Delete the organization variables `OWN_RUNNER_<NAME>` and `OWN_RUNNER_AUTHORS`, and set the runner group back to not allowing public repositories.

Workflows that read the runners of `actions/plan` keep working: without a heartbeat every job goes to a hosted runner.
