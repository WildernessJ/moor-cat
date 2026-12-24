---
status: Accepted
date: 2026-12-24
deciders: Claude (issue #158 asks for this decision)
phase: —
---

# ADR-0020: Completed reminders are loaded when the contact page opens, and are not in the snapshot

## Context

Meerkat writes a record each time a user completes a reminder. Its web app shows these records in
the contact's timeline. Issue #158 adds them to the contact page, and asks if the snapshot must
hold them, so that they show offline.

Meerkat 1.8.0 sends the records only from `GET /contacts/:id/reminder-completions`. The `includes`
parameter of `GET /contacts` does not know them, and no endpoint lists the records of all contacts.
Thus a refresh that downloads them must send one request for each contact. Meerkat's rate limit
gives each address a bucket of 500 requests, and the bucket gets 100 requests back each minute. An
account with 1,000 contacts empties the bucket on each refresh, and the refresh takes minutes.

## Decision

The app downloads a contact's completed reminders when the contact page appears, with one request.
It downloads them again when the page reappears, and after the user completes a reminder on the
page. It keeps them only in memory, in `ReminderHistory`, for as long as the page is open. The
snapshot and its file do not change. When the download fails, the page says so and shows Try Again.

## Alternatives considered

- **A — Put the records in the snapshot:** they show offline. But each refresh costs one request
  for each contact, and the rate limit then blocks edits and other refreshes.
- **B — Save the records of the pages that the user opened:** those pages show them offline. But
  the saved copy is complete for some contacts only, and it can be old. The page must then tell
  the user which of these is true. The file also needs a new format. That is much
  work for a list that nobody has asked to read offline.

## Consequences

- **Positive:** a refresh costs the same as before. The records on the page are current. The
  snapshot file keeps its format, and no more personal data is on the phone.
- **Negative / trade-offs:** offline, the page shows no completed reminders. It shows a message
  instead. Each time a contact page appears, the app sends one request.

## Confirmation

`ReminderHistoryTests` test the load, the reload and the failed load. No test stops a later change
that adds the records to the snapshot: this is a convention, not enforced.

## Links

- Issue #158.
- Related ADRs: ADR-0002, ADR-0004, ADR-0011, ADR-0016.
