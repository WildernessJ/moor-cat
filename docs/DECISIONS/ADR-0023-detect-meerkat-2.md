---
status: Enacted
date: 2026-12-28
deciders: Jason
phase: —
---

# ADR-0023: One flag detects Meerkat 2.0, and the oldest supported version stays 1.8.0

## Context

Meerkat 2.0.0 and 2.0.1 were released on 2026-12-27. 2.0 adds a trash, life events, gifts, images,
device sign-in and new contact fields, and it removes the contact's `anniversary` key. The app must
know which server it talks to: on 1.8.0 a delete is final, and on 2.0 it is not. Meerkat reports no
version in its API. ADR-0012 removed the markers for single features.

At `v2.0.1`, `GET /users/me` always has the `hidden_contact_tabs` key
(`backend/controllers/user_settings_controller.go`, no `omitempty`). 1.8.0 does not have it. The
reply does not depend on the account's data, so the check works at sign-in and with no contacts.

## Decision

The app reads one flag, "the server is Meerkat 2.0 or later", from the presence of
`hidden_contact_tabs` in `GET /users/me`. Each 2.0 feature uses this flag. The oldest supported
version stays 1.8.0, and the check of ADR-0012 for a server that is too old does not change.

## Alternatives considered

- **A — A marker for each feature:** finds partial support, but all these features came in one
  release, so the markers would always agree.
- **B — Raise the oldest version to 2.0:** removes the flag and the 1.8.0 code paths. It shuts out
  each user who has not updated since 2026-12-27, Jason's server and the App Review demo server
  included.
- **C — Look for the `anniversary` key on the contacts (as now, #150):** gives no answer for an
  account with no contacts.

## Consequences

- **Positive:** one check for all of 1.2. An empty account gives the correct answer.
- **Negative / trade-offs:** the Anniversary field and the "can't be undone" text stay for 1.8.0,
  and each 2.0 change is tested on both versions. The flag cannot tell 2.0 from a later release. A
  feature of a later release needs its own marker.

## Confirmation

`MeerkatRelease` holds the flag, and `MeerkatClient.storedFieldSettings()` reads it. Unit tests decode a
1.8.0 and a 2.0 `/users/me`. `make live-check` prints the release that it found; it ran with writes on a
1.8.0 and a 2.0.1 server (#85, 2026-12-28).

## Links

- Issue: #85. Related ADRs: ADR-0012, ADR-0019.
