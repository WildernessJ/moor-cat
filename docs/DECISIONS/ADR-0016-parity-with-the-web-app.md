---
status: Accepted
date: 2026-12-18
deciders: Jason
phase: —
supersedes: ADR-0011 (its "no contact delete" part only)
---

# ADR-0016: 1.0 matches Meerkat's web app for daily use, contact delete included

## Context

ADR-0011 (2026-12-09) says the app creates contacts but does not delete them, because a delete
cascades and cannot be undone. It records Jason's acceptance from his reply in that session:
"I accept, but I'm not in a rush to get to the app store, we'll continue to add edit
functionality until we have it all." On 2026-12-18 Jason said that "until we have it all" meant
parity with Meerkat's web app. The delete exclusion was one point inside a larger proposal and
was never decided on its own.

## Decision

The goal is that the app does what a normal user can do in Meerkat's web app for the resources
it shows. A parity audit (2026-12-18) found 16 gaps. Jason chose to hold 1.0 for the small,
often-used ones only (group A): contact delete behind a confirmation that says what else Meerkat
deletes and that it cannot be undone (#122); birthday reminders that follow a birthday edit, with
an on/off switch (#123, also a correctness bug); archive and unarchive (#124); skip a recurring
reminder (#125). The rest (groups B and C, #126) come after 1.0. Server administration stays out,
as `docs/GOALS.md` says.

## Alternatives considered

- **A: keep contact delete out (ADR-0011).** A mistaken tap cannot erase a contact, but the app
  falls short of the parity Jason asked for.
- **B: archive instead of delete.** Safer, and Meerkat supports it, but archive is not delete;
  parity needs both.
- **C: hold 1.0 for full parity (groups A, B and C).** Includes an Activities tab, reminder
  history, settings, duplicates and merge, and the network graph: weeks of work, not days.

## Consequences

- **Positive:** the app does what the web app does, so a user does not need the web app for
  daily work.
- **Negative / trade-offs:** a destructive action on a phone. The confirmation is the only guard.
  1.0 waits for #122 to #125. Until #126 is done, some web-app actions still need the web app.

## Confirmation

Issues #122 to #126 hold the audit's gaps. live-check deletes its test contact
through the app's write layer (#122).

## Links

- Related ADRs: ADR-0011 (delete part superseded), ADR-0004. Issues #122 to #126.
