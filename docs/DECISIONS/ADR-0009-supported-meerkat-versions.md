---
status: Superseded by ADR-0012
date: 2026-12-08
deciders: Jason, Claude (issue #25)
phase: —
superseded-by: ADR-0012
---

# ADR-0009: Moor Cat supports Meerkat 1.5.0 and later, and detects what an older server lacks

## Context

Meerkat reports no version: `/health` always says `"0.1.0"` (`docs/meerkat-api-1.8.0.md` §2).
Until #25, the refresh decoded every Meerkat 1.8.0 contact key as required, so it failed on every
older server with "The server's reply couldn't be read". Meerkat 1.8.0 was released on
2026-11-10.

Read from Meerkat's tags (first release with each feature the app uses):

| Meerkat | What it lacks that the app reads |
|---|---|
| 1.8.0 | nothing |
| 1.5.0 to 1.7.x | job history (`employment_histories`, `/contacts/:id/employment-history`), `is_deceased`, `deceased_date` |
| 1.2.0 to 1.4.x | also the `emails`, `phones`, `addresses`, `urls` and `impps` lists, prefix, middle name, suffix, the organization fields, anniversary and `enabled_contact_fields`. It has a single `email`, `phone` and `address` string instead. |
| before 1.2.0 | API tokens, so no sign-in |

Before 1.8.0, `GET /contacts` drops the names in `fields=` and `includes=` that it doesn't know;
it does not reject them. So one request works on every release from 1.5.0.

## Decision

- Moor Cat supports Meerkat 1.5.0 and later.
- `/users/me` is the first request of each refresh and of a token sign-in. When its reply has no
  `enabled_contact_fields` key (absent, not `null`), the client throws
  `MeerkatError.serverTooOld`: "Moor Cat needs Meerkat 1.5.0 or later." A password sign-in that
  meets such a server deletes the token it just made.
- When a downloaded contact has no `is_deceased` key, the snapshot records
  `missingFeatures = [.employmentHistory, .deceased]`. `is_deceased` has no `omitempty`, so a
  1.8.0 contact always has it. `employment_histories` is `omitempty` and cannot tell a 1.7 server
  from a contact with no jobs; both features came in 1.8.0, so `is_deceased` stands for both.
  With no contacts, nothing is recorded as missing, and there is nothing to show.
- Settings shows one line when the snapshot lacks a feature: "This server has no job history or
  deceased fields. They need Meerkat 1.8.0 or later." The contact page shows no message: a 1.7
  server stores no job history, so no data is hidden.
- Detection uses only the replies the refresh already gets. It sends no extra request; a password
  sign-in sends one `/users/me` after it makes the token.
- The sealed snapshot stores `missingFeatures`; its format version goes from 10 to 11.

## Alternatives considered

- **A: support only 1.8.0, with a clear "too old" message.** Less code, but a 1.5 to 1.7 user
  gets no app for the lack of two features they cannot use anyway.
- **B: support 1.2.0 to 1.4.x too.** The app would need a second mapping from the single
  `email`, `phone` and `address` strings, kept for releases more than five months old.
- **C: a message on each contact page where a missing section would be.** Issue #25 suggested
  this. On a 1.7 server it would repeat on every contact for a feature the server never had.

## Consequences

- **Positive:** a 1.5 to 1.7 server works, and an older one gets a message that names the fix.
- **Negative / trade-offs:** a feature that a later Meerkat removes or renames is not detected:
  the refresh still fails with "couldn't be read", now naming 1.5.0 to 1.8.0. Each new feature
  that an older supported server lacks needs its own marker key. The first launch after the
  update starts with no cache until its refresh, because of the new format version.

## Confirmation

- `ServerFeatureTests` decode 1.7-shaped contacts, a contact list with no contacts, and a
  pre-1.5 `/users/me`, and check that detection adds no request.
- `AppModelTests` check that a pre-1.5 server stores no credentials, and that a password sign-in
  there deletes its token.
- `SnapshotFileTests` round-trip `missingFeatures`.
- `make live-check` prints what the server lacks and skips the job endpoint on a server without
  it.
- Checked on 2026-12-08 with throwaway servers: Meerkat 1.7.0
  (`ghcr.io/meerkatcrm/meerkat-crm:1.7.0`) passed live-check with 0 mismatches, and the app
  showed the Settings line. Meerkat 1.4.1 (`ghcr.io/fbuchner/meerkat-crm-backend:1.4.1`, the
  API only) stopped live-check with `serverTooOld`, and the app showed the "too old" message at
  sign-in.

## Links

- Issue: #25.
- Related ADRs: ADR-0003 (sealed offline snapshot), ADR-0004 (the snapshot holds contact
  details).
