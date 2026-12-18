---
status: Accepted
date: 2026-12-18
deciders: Jason
phase: —
---

# ADR-0013: Trunk-based development, with a tag for each release

## Context

The repo goes public before 1.0 (#29). Readers judge a public repo by its process. Code reaches
`main` through pull requests, but nothing runs the tests on a pull request, no commit has a tag,
and checkpoint commits go straight to `main`. The question came up whether a permanent
development branch, merged into `main` at each release, is the better practice.

## Decision

`main` is the only long-lived branch, and it is always buildable. Code changes go through a
short-lived `feat/` or `fix/` branch and a pull request. Doc and spine changes go straight to
`main`, one checkpoint commit per session. Each build sent to App Review gets an annotated tag,
`v<marketing version>`, and a GitHub release (#120). A `release/<version>` branch is made from
a tag only when a released version needs a fix while `main` holds unreleased work; the fix is
merged back to `main`. After #29, CI runs the tests on every pull request (#119), and branch
protection on `main` requires a pull request and a passing check, with an admin bypass for
checkpoint commits.

## Alternatives considered

- **A — Permanent `develop` branch merged to `main` at release (git-flow):** made for teams that
  keep several versions in flight. For one developer it adds a branch to keep in sync and gives
  nothing that tags and on-demand release branches do not.
- **B — Every change through a pull request, docs included:** gives a check on each change, but
  a state-file edit needs no CI or review, and a PR per checkpoint adds noise.

## Consequences

- **Positive:** one branch to reason about; each release maps to one commit; a public reader sees
  a passing check on each pull request.
- **Negative / trade-offs:** unfinished work must not land on `main` in a state that cannot ship.
  A large feature lands only when done, or hidden behind a setting. Checkpoint commits bypass
  the branch protection, so they get no CI.

## Confirmation

After #119 and the branch protection: GitHub refuses a push of code to `main` without a pull
request and a passing check (admin bypass excepted). Until then this is a convention, not
enforced. Tags: manual review that each App Review build has a `v` tag (#120).

## Links

- Related: #29, #119, #120.
