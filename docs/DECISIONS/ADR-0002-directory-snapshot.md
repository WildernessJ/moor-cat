---
status: Accepted
date: 2026-12-03
deciders: Claude (pstack run on issue #2); Jason to confirm at review of PR #3
phase: —
---

# ADR-0002: One directory snapshot feeds search and the contact page

## Context

Meerkat 1.8.0 has no change feed, no ETags and no `since` filter. Its rate limit is 100 requests
per minute per client IP, and all clients behind one proxy can share it. Relationship rows are
one-directional. The planned offline cache needs a full refresh. Issue #2 named the per-contact
endpoints `/contacts/:id/relationships` and `/contacts/:id/incoming-relationships`.

## Decision

The app downloads every contact, with its outgoing relationship rows, as one immutable `Directory`
value: `GET /contacts?includes=relationships&include_archived=true&limit=100`, paged. Search and the
contact page are pure functions on that value and send no requests. Incoming relationships are
derived from the same rows. The per-contact relationship endpoints are not called.

## Alternatives considered

- **A: server search per keystroke, plus per-contact relationship calls.** This is the literal shape
  of issue #2. It spends the shared rate limit on each keystroke and tap, gives every screen its own
  loading and error state, and the offline cache would need a second data path.
- **B: a repository protocol with live and cached implementations.** It is a layer with one
  implementation until a cache exists.
- **C: SwiftData as the store.** It adds a mutable store with insert and delete-when-missing logic
  before offline support is planned.

## Consequences

- **Positive:** search and navigation are instant. The offline cache is this value, saved to disk.
  Outgoing and incoming relationships cannot disagree.
- **Negative / trade-offs:** data is as old as the last refresh. Each refresh downloads everything
  (about one request per 100 contacts). A contact added during a multi-page refresh can be missed
  until the next refresh.

## Confirmation

`make live-check` compares the derived relationships with the per-contact endpoints for every
contact on a real server, and fails on any mismatch.

## Links

- Source handoff / PR: https://github.com/WildernessJ/moor-cat/pull/3
- Related ADRs: —
