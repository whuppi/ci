# Commits from tools

The text for a package's `CONTRIBUTING.md`. A package links it, at the whuppi/ci version it pins, with these two lines:

```markdown
## Who authors a commit

A person authors a commit and answers for it: see https://github.com/whuppi/ci/blob/vX.Y.Z/docs/COMMIT_PEOPLE.md
```

## The rule

A person authors a commit and answers for it, and a tool is not its author, committer or trailer. Use any tool you like. Say which, and how, in the pull request's description, which no check reads.

The check catches what tools write by default. It is a convention check, not a control against a person who means to hide a tool, who deletes a line. What holds against that is review of `.github/`: a pull request chooses the workflow and the pinned release that run the check, so a package adds a `CODEOWNERS` line for `.github/`, its own step.

## What is checked

The commit-msg hook (`make hooks` installs it) checks the commit you are making. The pull request job checks the commits the pull request brings. Both fail a commit when:

- the author's or the committer's name is a whole name a tool writes (`Claude` is, `Claude Dupont` is not), or the address is a tool's;
- a `Co-authored-by`, `Signed-off-by`, `Reviewed-by`, `Reported-by`, `Helped-by`, `Co-developed-by`, `Authored-by`, `Suggested-by`, `Acked-by`, `Tested-by` or `On-behalf-of` trailer names a tool;
- an `Assisted-by`, `Generated-by` or `Generated-with` trailer, or a line that starts with `Generated with`, gives a tool's full name, alone or followed by a separator (`Claude Code`, `Claude Sonnet 5`, `aider (model)`); a word inside prose does not count;
- a tool's address is in any line of the message.

A message that only talks about a tool passes. The tools are listed in [`tool/ai-tools.txt`](../tool/ai-tools.txt).

## When your commit fails

The failure prints the commands that fix it. The usual two:

- A tool is the author: set `git config user.name` and `git config user.email` to yourself, then `git commit --amend --reset-author`.
- A tool is in a trailer: delete the line with `git commit --amend`.

Many tools add these lines by default. Turn the setting off in the tool, or delete the line before you commit.

## A person or a bot that the list would stop

A person can commit under exactly a tool's name. A trailer with a name and no address gets the name alone; write the address too, and allow that exact `Name <address>`. A package can allow them in `commit-people-allow.txt` in its `tool/` folder, one exact `Name <address>` a line; a line that starts with `#` is a comment. The GitHub Actions bot and Dependabot are always allowed. A maintainer adds the line on the base branch.

## Switching the check off

A package switches the check off with `check=off` in `commit-people.conf` in its `tool/` folder; `check=on`, or no file, leaves it on.

## From which commit on

A `since=<commit>` row beside it means that commit, and what is older, are not judged. A package sets it to the commit at which it moved its pin, or, when its pull requests are squashed, to the tip of its base branch at that time, so that history from before the rule, which nobody can rewrite, does not fail its first promotion.

A pull request is judged by the copies of these two files on its base branch, so a change to them applies after it is merged; this stops an accident, not a person. The one exception: when the base branch has no `commit-people.conf` yet, `since=` of the pull request's copy is used, which is how the first promotion after a package turned the rule on passes. The commit-msg hook reads your working tree. A pull request whose own copy of either file is malformed fails, although that copy is not used.
