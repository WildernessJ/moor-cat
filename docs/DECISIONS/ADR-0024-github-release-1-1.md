---
status: Accepted
date: 2026-12-28
deciders: Jason
phase: —
---

# ADR-0024: 1.1.0 is a GitHub release only, and 1.2 replaces 1.0.0 in App Review

## Context

1.0.0 has waited for App Review since 2026-12-20. Its build cannot refresh against Meerkat 2.0
(#150). `main` holds finished work that no release has. Under ADR-0013, a version gets a tag and a
GitHub release when its build goes to App Review.

## Decision

Tag 1.1.0 on `main` and publish it as a GitHub release now, with no App Review submission. The
Meerkat 2.0 work is version 1.2. When 1.2 is ready and Apple has not approved 1.0.0, take 1.0.0 out
of review and submit 1.2. Later versions follow ADR-0013 again.

## Alternatives considered

- **A — Replace 1.0.0 now with the fixed build (`fix/1.0.0-meerkat-2`):** the first public version
  would work on Meerkat 2.0 sooner. Jason prefers to swap once, for 1.2.
- **B — Hold 1.1.0 until Apple approves 1.0.0:** keeps the rule, but finished work waits for Apple.

## Consequences

- **Positive:** `main` is free for 1.2, and 1.1.0 has a fixed commit.
- **Negative / trade-offs:** 1.1.0 has no build to install; a user must build it from source. If
  Apple approves 1.0.0 first, that build still fails on Meerkat 2.0. Release is manual, so Jason
  can hold it.

## Confirmation

Manual review: the `v1.1.0` release text says that it is not on the App Store.

## Links

- Issues: #29, #120, #150. Related ADRs: ADR-0013.
