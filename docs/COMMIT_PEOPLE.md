# A person authors every commit

The text for a package's `CONTRIBUTING.md`. A package links it, at the whuppi/ci version it pins, with these two lines:

```markdown
## Who authors a commit

A person authors every commit and answers for it: see https://github.com/whuppi/ci/blob/vX.Y.Z/docs/COMMIT_PEOPLE.md
```

## The rule

A person authors every commit and answers for it. No tool is the author, the committer, or named in a trailer.

Use any tool you like. Say which, and how, in the pull request's description, which no check reads.

## What is checked

The commit-msg hook (`make hooks` installs it) checks the commit you are making. The pull request checks every commit of the pull request. Both fail a commit when:

- the author's or the committer's name is a whole name a tool writes (`Claude` is, `Claude Dupont` is not), or the address is a tool's;
- a `Co-authored-by`, `Signed-off-by`, `Reviewed-by`, `Reported-by` or `Helped-by` trailer names a tool;
- an `Assisted-by`, `Generated-by` or `Generated-with` trailer, or a line that starts with `Generated with`, names a tool.

A message that only talks about a tool passes. The tools are listed in [`tool/ai-tools.txt`](../tool/ai-tools.txt).

## When your commit fails

The failure prints the commands that fix it. The usual two:

- A tool is the author: set `git config user.name` and `git config user.email` to yourself, then `git commit --amend --reset-author`.
- A tool is in a trailer: delete the line with `git commit --amend`.

Many tools add these lines by default. Turn the setting off in the tool, or delete the line before you commit.

## A person or a bot that the list would stop

A person can commit under exactly a tool's name. A package can allow them in `commit-people-allow.txt` in its `tool/` folder, one exact `Name <address>` a line; a line that starts with `#` is a comment. The GitHub Actions bot and Dependabot are always allowed. A maintainer adds the line on the base branch.

## Switching the check off

A package switches the check off with the one row `check=off` in `commit-people.conf` in its `tool/` folder; `check=on`, or no file, leaves it on.

A pull request is judged by the copies of these two files on its base branch, never its own, so a change to them applies after it is merged; the commit-msg hook reads your working tree. A pull request whose own copy of either file is malformed fails, although that copy is not used.
