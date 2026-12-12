---
status: Accepted
date: 2026-12-12
deciders: Jason, Claude (issue #104)
phase: —
supersedes: ADR-0009
---

# ADR-0012: Moor Cat supports Meerkat 1.8.0 and later

## Context

ADR-0009 supports Meerkat 1.5.0 and later. It detects a 1.5 to 1.7 server from a contact with no
`is_deceased` key, and it turns off job history, the deceased fields and one kind of reminder
completion there.

Each feature that an older release lacks needs a marker key, a `ServerFeature` case and a test on
a throwaway container. Older releases also have bugs that the app must work around. One example:
on 1.5.0 to 1.7.x, completing a repeating reminder that counts from its due date sets
`completed: true` and never moves its date. The reminder then stays overdue in the app and in
Meerkat's own contact page (checked in Meerkat's source and on the dev server, 2026-12-12).

Meerkat 1.8.0 was released on 2026-11-10. Meerkat users run their own servers and update by
pulling a new image.

Meerkat reports no version (`docs/meerkat-api-1.8.0.md` §2). On 1.8.0, `GET /users/me` returns
`CurrentUserResponse`. Its `hide_empty_contact_fields` key is a `bool` with no `omitempty`, so
every 1.8.0 reply has it (backend/models/dtos.go, user.go). The key is not in 1.7.0's backend.
This comes from the source; it was not probed on a 1.7 server.

## Decision

Moor Cat supports Meerkat 1.8.0 and later. When the `/users/me` reply has no
`hide_empty_contact_fields` key, the client throws `MeerkatError.serverTooOld`: "Moor Cat needs
Meerkat 1.8.0 or later." This check replaces the `enabled_contact_fields` check of ADR-0009. The
app does not detect or turn off single features. The minimum goes up only when a later release
fixes or adds something that the app needs; a new Meerkat release alone does not raise it.

## Alternatives considered

- **A: keep ADR-0009 (1.5.0 and later).** A 1.5 to 1.7 user keeps the app with three features
  off. Each older-release bug needs its own workaround, and each new feature needs a marker key.
  Jason does not want this cost (2026-12-12).
- **B: support only the latest Meerkat release.** Each Meerkat release would remove support for
  the one before it, even when the app does not need the new release.
- **C: detect 1.8.0 from the `is_deceased` contact marker.** It works only when the account has
  a contact. `/users/me` works at sign-in, before the app shows anything.

## Consequences

- **Positive:** `ServerFeature`, `missingFeatures`, the Settings notice and the reminder
  completion gate go away. A new feature needs no marker key while 1.8.0 has it. Tests on
  1.5.0 to 1.7.x containers are no longer necessary.
- **Negative / trade-offs:** a 1.5 to 1.7 user gets no app, only the message, until the server is
  updated. The marker comes from the source, so a later release that removes or renames
  `hide_empty_contact_fields` would be refused as too old. The snapshot format version goes up,
  so the first launch after the update starts with no cache until its refresh.

## Confirmation

- Unit tests decode a 1.7-shaped `/users/me` and expect `serverTooOld`, with no stored
  credentials. A password sign-in there deletes its token.
- `make live-check` on the dev server (1.8.0) passes.

## Links

- Issue: #104.
- Related ADRs: ADR-0009 (superseded), ADR-0011 (editing).
