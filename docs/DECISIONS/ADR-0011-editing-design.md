---
status: Accepted (2026-12-18: its "no contact delete" part is superseded by ADR-0016)
date: 2026-12-09
deciders: Jason (accepted 2026-12-09, issue #76); Claude (read Meerkat 1.5.0 and 1.8.0 write handlers)
phase: —
---

# ADR-0011: The app edits every resource it shows, online only, with a check for changes before each write

## Context

The app ships on the App Store only once it can edit (`docs/GOALS.md`). ADR-0004 says an edit
starts from a fresh GET, never from the snapshot, and that edits are online only. Issue #76 asks
which resources the app edits, whether it creates and deletes, what happens on a conflict,
whether offline holds, and which Meerkat releases editing supports.

Facts from Meerkat's source (v1.8.0, compared with v1.5.0):

- `PUT /contacts/:id` sets every field of `ContactInput` from the request body. A field that the
  body leaves out is cleared, including `circles`, `custom_fields`, `emails`, `phones` and
  `addresses`. Since 1.8.0, a blank Organization, Department, Job title or Role keeps the stored
  value. On 1.5.0, a blank value clears it.
- No write endpoint reads `If-Match`, an ETag or `updated_at`. The server cannot detect a
  conflicting write. The last write wins.
- No write endpoint takes an idempotency key. A `POST` that times out can still create the record.
- On 1.5.0, `PUT /reminders/:id` writes with GORM `Updates`, which skips zero values. A field
  cannot be cleared and a flag cannot be turned off on that release.
- Notes, activities and reminders each have a `GET /<resource>/:id`. Relationships and
  employment history have only the per-contact list GET.

## Decision

**Scope.** The app edits every resource it shows: contact fields (with circles and custom
fields), notes (contact and journal), reminders (with Complete), activities, relationships,
employment history and the profile photo (change; remove once a Meerkat release has the endpoint). Jason is not in a hurry for the App Store: the app
goes there when all of these are done (2026-12-09). Work goes one resource at a time, one issue
each, in the order in PROJECT_STATE `## Next up`.

**Create and delete.** The app creates, edits and deletes notes, reminders, activities,
relationships and employment entries. It creates contacts. It does not delete contacts: the
delete cascades and cannot be undone, so the web UI keeps it.

**Write protocol.** One shared write layer does this for every update:

1. The edit screen opens from a fresh GET of the record (ADR-0004).
2. On Save, the app GETs the record again. If the record differs from the copy the screen
   opened with, the app writes nothing. It tells the user that the record changed on the server
   and offers Reload.
3. If the record is unchanged, the app builds the request body from the server's JSON, as
   received, and replaces only the keys that the user edited. Keys the app does not know stay
   as the server sent them, so a newer Meerkat's new fields are not cleared.
4. After a successful write, the app updates the snapshot from the response or from a refresh.

A window stays open between the second GET and the write. Meerkat has no conditional write, so
the app cannot close it.

**Offline.** Edits are online only, as ADR-0004 says. When a save fails, the app keeps the
draft on screen, so no typing is lost. After a failed `POST`, the app fetches the list again and
looks for the new record before it offers Retry, because the first request may have created it.

**Server versions.** Editing supports Meerkat 1.5.0 and later (ADR-0009). Each resource's issue
tests its writes on throwaway containers of older releases. Where a release cannot do an edit
correctly, the app does not offer that edit on that release (for example, clearing a reminder
field on 1.5.0).

## Alternatives considered

- **A: a first set of resources before the App Store, the rest after.** Gets to the store
  sooner. Not chosen: Jason wants all editing first.
- **B: write without the second GET.** One request fewer per save. Not chosen: a write from a
  stale screen silently overwrites a change made elsewhere, such as in the web UI.
- **C: build the body from the app's own model.** Simpler code. Not chosen: a key that a later
  Meerkat adds would be cleared by every save from the app.
- **D: a queue of offline edits.** Lets the user edit in a dead zone. Not chosen: it needs a sync
  engine and conflict merge, and a replayed `POST` can make a duplicate.
- **E: edit only on Meerkat 1.8.0 and later.** Less testing. Not chosen: the API reports no
  version, so the app would have to guess the release from response keys, and users of 1.5.0 to
  1.7.x would get a read-only app.
- **F: delete contacts in the app.** Complete parity with the web UI. Not chosen: a mistaken tap
  loses the contact's notes, activities and reminders for good.

## Consequences

- **Positive:** an edit from the app cannot clear a field that it does not show or know. A change
  made elsewhere after the screen opened is not lost, except in the short window above.
- **Negative / trade-offs:** each save costs an extra request against the shared rate limit. The
  App Store release waits for seven resources. The test matrix grows with each release in the
  supported range. No edits are possible without a connection.
- **Rule:** no code builds a write body from snapshot data or from the app's model alone
  (convention, not enforced: a request built by hand bypasses it). Review it in each resource's PR.

## Confirmation

- Unit tests of the write layer, against `StubServer`: a changed record stops the write; an
  unknown key in the GET reaches the PUT unchanged; a failed `POST` leads to a list fetch before
  Retry.
- `make live-check` or the live UI test grows a create, edit and delete round trip per resource
  on the dev server.
- Each resource's PR records which older releases it ran on.

## Links

- Issue: #76. Blocks #29.
- Related ADRs: ADR-0004 (edits start from a fresh GET), ADR-0009 (supported versions).
