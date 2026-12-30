---
status: Accepted
date: 2026-12-30
deciders: Jason (2026-12-30); Claude
phase: —
---

# ADR-0027: When GitHub gives CI no runner, the same steps on the Mac let a session merge

## Context

The ruleset "Main" requires the check `test`, which needs GitHub's `xcode-27` runner. From
2026-12-21 to 2026-12-30, 29 of 83 attempts that were not cancelled early got no runner, and GitHub
cancelled each after 15 minutes. Other projects report the same (actions/runner#4833). The automatic
rerun (PR #170) helps, but the misses come in clusters, and a pull request can wait an hour for a
runner.

## Decision

`make ci-local PR=<number>` runs the steps of `.github/workflows/test.yml` on the Mac: on the pull
request's head merged with `main`, in a fresh clone, with the workflow's Xcode and XcodeGen
versions. When no attempt for a commit got a runner and ci-local passed on that commit, a session
may merge it with the admin bypass and `--match-head-commit`. A test failure in either place blocks the
merge. Pushes to `main` that change only docs no longer run CI.

## Alternatives considered

- **A — The Mac as a self-hosted runner, switched on when needed:** the repo is public. A pull
  request from a fork can name the runner in its own copy of the workflow. Its job waits in the
  queue until the runner is on. Only the approval setting for fork pull requests would stop it.
- **B — More automatic attempts:** six attempts can take 90 minutes.
- **C — Another runner label:** `macos-26` has no Xcode 27 and has the same problem.
- **D — Accept a commit status from the Mac as the required check:** the ruleset would have to take
  `test` from any source, so it would guard less on every pull request.

## Consequences

- **Positive:** a missing runner costs about 15 minutes plus a local run. No code from a fork runs
  on the Mac through ci-local. A docs push no longer cancels the CI run of the merge before it.
- **Negative / trade-offs:** the conditions for the bypass are a convention, not enforced: the
  administrator can merge with no check at all. The Mac is not a clean machine: its installed tools
  can hide a missing dependency. CI on the push to `main` checks the merge later, if it gets a
  runner.

## Confirmation

`scripts/ci-local.sh` stops when its Xcode or XcodeGen version differs from the workflow's, and
when the pull request is from a fork. Its list of steps is a copy: when the workflow's steps
change, change the script too (manual review).

## Links

- Rules: CLAUDE.md, Commands.
- Related ADRs: ADR-0013 (releases and branches).
