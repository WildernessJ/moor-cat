---
status: Accepted
date: 2026-12-27
deciders: Claude (issue #161 asks for the settings and for "hide empty fields")
phase: —
supersedes: ADR-0004 (its "hides empty fields" part only)
---

# ADR-0021: The contact page follows "hide empty fields", and a settings write is one change to the server's list

## Context

Meerkat keeps three field settings for each account: the enabled contact fields, the custom field
names, and "hide empty fields". Issue #161 lets the user change them in the app. ADR-0004 hid empty
fields always, because the app was read-only then. The app now edits contacts.

Each setting has one `PATCH` endpoint, which replaces the whole value. Meerkat 1.8.0 does not check
the field keys. Later servers have keys that the app does not know: upstream `main` has `note`.
When a custom field name changes or goes, Meerkat changes only the list of names. The values stay on
the contacts under the old name, and no screen shows them until the name returns.

## Decision

The contact page follows `hide_empty_contact_fields`. When it is off, each enabled field and each
custom field with no value shows a row with "—". Meerkat's default is off.

The app sends a settings change as one change, not as a list from the screen. It reads
`GET /users/me`, applies the change to the stored value, and sends the result. Keys that the app does
not know stay in the list. An account that never chose its fields starts from Meerkat's 1.8.0
defaults. A repeated change has the same result, so Try Again sends it again. Changes go one at a
time, in order.

A rename changes only the name, as Meerkat's API does. When contacts have values under the old name,
the app says how many, and says that the values stay under the old name.

## Alternatives considered

- **A — A form with Save that sends the screen's list:** one request for many changes. But it drops
  keys that the app does not know, and it needs a conflict check.
- **B — Keep hiding empty fields always:** a shorter page. But the app ignores a setting that the
  user can see and change.
- **C — Move the values on a rename:** what a user expects. But Meerkat has no endpoint for it. The
  app must update each contact with two requests, and a failure in the middle leaves the values
  under two names.

## Consequences

- **Positive:** a change in the app cannot remove a field key that only the web app knows.
- **Negative / trade-offs:** an account with Meerkat's default sees more rows on the contact page
  than in version 1.0. Between the read and the `PATCH`, a change from another client can be lost:
  Meerkat has no version check. On a server later than 1.8.0, the first change of an account that
  never chose its fields leaves out that server's new default fields.

## Confirmation

Unit tests check that unknown keys stay in the sent list. With `MEERKAT_ALLOW_WRITES=1`,
`make live-check` makes each change on a real server and restores the old values.

## Links

- Issue #161.
- Related ADRs: ADR-0004, ADR-0011, ADR-0016.

## Addendum 2026-12-30: the birthday filter is sent whole

Meerkat 2.0 has a birthday circle filter (#192): a mode and a list of circles. Meerkat refuses a mode
with no circle, so a change of mode alone cannot be sent. The screen keeps a draft, and Save sends the
whole filter as one change. This is alternative A, for this setting only. It drops no key that the app
does not know, because circles are names that the user typed. A change that the web app makes between the
last refresh and Save is lost.

`GET /users/me` does not hold the filter. The refresh reads it with one more request, only on 2.0. A
change of the filter reads `GET /users/birthday-circle-filter` instead of `/users/me`, and the other
changes do not read it. A repeated change has the same result here too: the app sends no write when the
server already has the same mode and circles.
