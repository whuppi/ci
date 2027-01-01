# The brake of the virtual Macs

The switch of the virtual Macs is the model's `virtual_macs` (`tool/support.yaml`). It is part of each repository's tree and pin, so turning it off everywhere takes one change in every repository. The brake is the one act above it: one commit in whuppi/ci sends every Mac row of every repository back to hosted Macs, without a pull request and without a release. It can only turn the machines off. It never turns them on for a repository whose model says off.

## The file

The file `brake` on the branch `brake` of whuppi/ci. That branch holds this file and nothing else.

```
on
```

or, to pull it:

```
off
Apple asked us to stop on 12.01.2027
```

The first line is `on` or `off`. Under `off` stands one line that says why, and runs print it. Anything else in the file counts as pulled.

## Pulling and releasing it

Only a repository admin can push to the branch.

```bash
git fetch origin brake
git switch brake
printf 'off\n%s\n' 'the reason, in one line' > brake
git commit -am 'brake: off' && git push origin brake
```

To release it, write `on` and push the same way. The branch's history records who pulled it, when and why.

## What a run does

- **At its plan.** A run whose model says on reads the brake once, with its own token. A pull request from a fork reads it too. A run whose model says off never reads it.
- **Pulled, or not readable.** The Mac rows run on hosted Macs, and a warning says which of the two it was. A read is tried three times first. A brake that a network fault could release would be no brake, and the price of a wrong "off" is a wait for a hosted Mac, never a wrong result.
- **A run already planned.** The `macos-vm` capability reads the brake once more before it boots. It refuses with "the brake was pulled after this run was planned; re-run all jobs". A run again of all jobs plans anew and takes the hosted runners. A release does that safely, since each of its steps that finds its work done leaves it.
- **A machine already running** goes on. Cancel the run when it has to stop now: `gh run cancel <id>`.

Each machine has one notice in the plan that says which place decided: `on by the model`, `off by the model`, `off by the brake of whuppi/ci at <commit>: <reason>`, or `off: the brake could not be read`. The gate's summary repeats it.

## Setting it up

Make the branch with the one file, then apply the two rulesets that hold it. Only an admin pushes to it, and nobody, the admin included, force-pushes or deletes it:

```bash
bash tool/ci/print_ruleset.sh --brake | while read -r ruleset; do
  gh api --method POST repos/whuppi/ci/rulesets --input - <<< "$ruleset"
done
```

## Outside the organization

The `plan` action and the row actions (`actions/row`, `actions/row-setup`, and `macos-vm` itself) take the input `brake`: the repository whose `brake` branch they read, `whuppi/ci` when absent. A user of ci outside whuppi names a repository of their own, or `none` for no brake, and passes the same value to the plan step and to the row's step (`.github/row-steps.yml`). In a repository of whuppi the input stays absent: the workflow lint refuses another value.
