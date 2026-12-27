---
status: Accepted (2026-12-27: its "hides empty fields" part is superseded by ADR-0021)
date: 2026-12-04
deciders: Jason (approved the direction 2026-12-04, before the probe); Claude (issue #11)
phase: —
---

# ADR-0004: The snapshot holds each contact's details, and edits never start from it

## Context

The first release shows contact fields, notes, activities, reminders and employment history
(`docs/GOALS.md`), and it must work offline. ADR-0002 downloads every contact into one
`Directory` snapshot, but the snapshot holds only names, birthdays, the archived flag and
relationships. `GET /contacts` can return each contact's details in the same pages through
`includes=`. A later release adds editing, and `PUT /contacts/:id` replaces the whole contact.
The probe for this decision is `docs/meerkat-api-1.8.0.md` §9 item 7.

## Decision

The snapshot holds every contact's details: the contact fields the web UI offers
(`CONTACT_FIELDS` in Meerkat's frontend), custom fields, notes, activities, reminders and
employment history. The refresh adds `notes,activities,reminders,employment_history` to
`includes=` on the existing paged request, and fetches `GET /users/me` once for
`enabled_contact_fields` and `custom_field_names`. All of it is one snapshot: a failure on any
request fails the whole refresh, as today. Activity participants are derived by grouping
activity ids across contacts, because the list does not return them. The app shows the fields
that `enabled_contact_fields` enables (`null` means the web UI default: all but `role` and
`work_information`), and hides empty fields: a read-only app has no use for an empty field.

The snapshot is a read cache. An edit, when editing comes, starts from a fresh
`GET /contacts/:id` and sends back every field it got. Snapshot data is never the body of a
write. Edits are online-only: with no network, the app shows contacts but does not edit them.

## Alternatives considered

- **A: fetch details per contact on demand** (`GET /contacts/:id`). The download stays small,
  but each contact page needs a request and its own loading and error state, offline shows only
  pages opened before, and opening many contacts spends the shared rate limit (100 per minute
  per IP).
- **B: a separate snapshot or file per detail type.** No gain: the details come in the same
  responses, and several files can disagree after a partial refresh.
- **C: follow `hide_empty_contact_fields`.** The web UI shows empty fields because it edits
  them. In a read-only app an empty field is noise.

## Consequences

- **Positive:** every first-release screen works offline from one value. A refresh costs the
  same number of requests plus one (`/users/me`). Contact page, birthdays and reminders screens
  send no requests.
- **Negative / trade-offs:** the download and the sealed file grow with the user's notes. On
  Jason's server the growth is 5 %, but a server with many long notes pays on every refresh; if
  that shows up, notes can move to an on-demand fetch without changing the rest. The snapshot
  format version goes from 1 to 2, so the first launch after the update starts without a cache
  until its refresh. Participant lists depend on derivation, which is read from the source and
  not yet seen on a real activity.
- **Rule for editing:** no code builds a write request from snapshot data (convention, not
  enforced until editing exists; review it then).

## Confirmation

- Unit tests decode a page with every `includes=` key present and absent, and check derived
  activity participants against a stubbed `GET /activities?include=contacts`.
- `make live-check` grows to compare snapshot notes, reminders, activities and employment with
  the per-contact endpoints.
- `SnapshotFileTests` reject a version 1 file as no cache.

## Links

- Issue: #11. Plan: PROJECT_STATE Next up, groups 2 and 3 (#12-#17).
- Related ADRs: ADR-0002 (directory snapshot), ADR-0003 (sealed offline snapshot).

## Addendum 2026-12-23: activities come from `GET /activities`

The refresh no longer asks for `activities` in `includes=`, and the app no longer derives an
activity's participants from the contacts that list it. It downloads
`GET /activities?include=contacts`, page by page, after the contacts. The participants are the
contact ids in each reply.

- **Why:** an activity with no participants is on no contact's list, so the snapshot never held
  it (#157). One source for all activities replaces the derivation. A second download only for
  the missing ones would need both.
- **Cost:** one request per 100 activities, about 308 KB of JSON per 100 (measured on the dev
  server with 303 activities).
- A failed `GET /activities` fails the whole refresh, as `GET /notes` does (ADR-0008).
- The snapshot format does not change: it could already hold an activity with no participants.
