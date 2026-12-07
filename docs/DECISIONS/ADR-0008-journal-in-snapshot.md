---
status: Accepted
date: 2026-12-07
deciders: Jason, Claude (issue #23)
phase: —
---

# ADR-0008: The journal rides in the snapshot

## Context

Meerkat notes that belong to no contact are a journal. Jason writes in it, and Meerkat's web UI
lists these notes on its Notes page. The refresh does not download them: `GET /contacts` sends
only the notes of each contact. `GET /notes` sends the notes with no contact, newest first, in
pages of up to 100. Issue #23 asks for a Journal screen and asks the design to decide whether
the journal works offline.

Measured on 2026-12-07:

- The dev server holds 84 journal notes: one page. Jason's server holds 0.
- The refresh already pages `GET /contacts` 100 at a time: 11 requests for 1,008 contacts on dev.
  The journal adds one request per 100 notes.
- Meerkat's rate limit refills 100 requests a minute per IP, with a burst of 500.

Every other screen works offline from the snapshot (ADR-0003, ADR-0004).

## Decision

The snapshot holds the journal. `Snapshot.journal` is a `Journal`: a list of `Note`, newest
first (`date DESC, id DESC`, Meerkat's order) and one note per id. `MeerkatClient.snapshot()` is
the one download call. It gets the field settings, then every contact page, then every
`GET /notes` page, one request at a time. `AppModel` and `make live-check` both call it. The
sealed file stores the journal, and its format version goes from 9 to 10.

The Journal screen reads the snapshot, so it works offline. Its search runs on the phone, with
the contact search's case and accent folding. The refresh pages the download, and the list
draws rows as the user scrolls.

## Alternatives considered

- **A: fetch the journal on demand, page by page as the user scrolls.** The download stays the
  same size. But the Journal would be the only screen that is blank offline, and it would need
  its own loading, error and end-of-list states. The saving is one request per 100 notes.
- **B: put the journal in `Directory`.** No new snapshot field. Rejected: `Directory` is the
  contact graph, and a journal note has no contact.
- **C: `AppModel` calls `journal()` next to `directory()`.** The same data, but `AppModel` and
  live-check would each repeat the list of downloads, and the two lists could drift apart.

## Consequences

- **Positive:** the Journal works offline like every other screen. A new downloaded resource
  changes the client and the snapshot file, not `AppModel`.
- **Negative / trade-offs:** a failed `GET /notes` fails the whole refresh, as a failed contacts
  page does now. The app then keeps the old snapshot and shows the error. Each refresh costs one
  more request per 100 journal notes. A journal of thousands of notes adds tens of requests;
  nothing caps that. The first launch after the update starts with no cache until its refresh,
  because of the new format version.

## Confirmation

- `JournalTests` check the order, one note per id, the search and the lookup by id.
- `ClientTests` page `GET /notes` and read `"notes": null` as an empty journal.
- `AppModelTests` check that a refresh keeps the journal for offline use, and that a failed
  `GET /notes` keeps the old snapshot and sets `refreshError`.
- `SnapshotFileTests` round-trip a journal.
- `make live-check` compares the snapshot's journal with every page of `GET /notes`: ids in
  order, date and content.

## Links

- Issue: #23.
- Related ADRs: ADR-0003 (sealed offline snapshot), ADR-0004 (the snapshot holds contact
  details), ADR-0007 (tabs; second addendum: the Journal tab).
