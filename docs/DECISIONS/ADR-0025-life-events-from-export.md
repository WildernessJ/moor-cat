---
status: Accepted
date: 2026-12-29
deciders: Claude (issue #151)
phase: —
---

# ADR-0025: On Meerkat 2.0, the refresh reads life events from the CSV export

## Context

Meerkat 2.0 removes a contact's `anniversary` field and makes a life event of it. A life event has a
type, a date and a note. Until now, the app showed no anniversaries from a 2.0 server (#151).

ADR-0004 puts every contact detail in the snapshot, so that the app shows it offline. But in Meerkat
2.0.1, no list of contacts holds life events: `includes=` does not know them, and `/search` does not
find them. Two requests give them. `GET /contacts/:id/life-events` gives those of one contact.
`GET /export` gives a CSV file of the full account, with a `LIFE EVENTS` section.

Meerkat's rate limit gives each address a bucket of 500 requests, and the bucket gets 100 requests
back each minute.

## Decision

On Meerkat 2.0, each refresh sends one `GET /export` and reads the `LIFE EVENTS` section. The events
go into the contact's details, in the snapshot and in its file. `ExportFile` finds the sections and
finds the columns by name. It makes text only from the section that it is asked for. ADR-0004 also applies here: an
export that the app cannot read fails the full refresh. On Meerkat 1.8.0, the app does not send this
request.

An edit does not use the export. It starts from the contact's own list, as for a job (ADR-0011).

## Alternatives considered

- **A — One request for each contact on each refresh:** simple JSON. But an account with 1,000
  contacts then empties the rate limit's bucket on each refresh, and the refresh takes minutes.
- **B — Load the events when the contact page opens, as ADR-0020 does for completed reminders:** no
  export and no change to the snapshot. But an anniversary then does not show offline, and it did
  before 2.0. Completed reminders are history that is not often read; an anniversary is a fact that a user looks up.
- **C — Wait until Meerkat adds life events to `includes=`:** the smallest code. But no release has
  it, and the anniversaries stay away until then.

## Consequences

- **Positive:** life events show offline. A refresh costs one more request, for an account of any
  size. The same reader can give the gifts (#153).
- **Negative / trade-offs:** the export holds the full account, so each refresh downloads the
  contacts and notes a second time. For 1,008 contacts it is 1.6 MB and takes 0.2 s (measured on
  2026-12-29). The export is a file for people, not an API with a schema: if a later release renames
  the section or a column, the refresh fails until the app changes. When Meerkat adds an
  `includes=` for life events, use that instead.

## Confirmation

`ExportFileTests` and `LifeEventDownloadTests` test the reader, the failed refresh, and that a 1.8.0
server gets no export request. On a 2.0 server, `make live-check` compares the life events of each contact
in the snapshot with `GET /contacts/:id/life-events`.

## Links

- Issue: #151. Later: #153 (gifts).
- API: `docs/meerkat-api-2.0.1.md` §8 and §12.2.
- Related ADRs: ADR-0004, ADR-0011, ADR-0020, ADR-0023.
