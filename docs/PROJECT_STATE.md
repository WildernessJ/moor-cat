# Project State — Moor Cat

_Last updated: 2026-12-02_

## Live now
- Scaffold only, with the app icon from `design/logo-source.jpg`: an empty SwiftUI app (`Moor Cat`,
  `org.holdy.moorcat`, iOS 26+, iPhone) and a one-test Swift Testing target. `make build` and
  `make test` pass on the iOS 27.2 simulator (2026-12-02).
- Goals confirmed (`docs/GOALS.md`): public, open-source (MIT, ADR-0001), read-only first, offline
  cache. The GitHub repo is still private.

## Next up
1. `[pstack]` #2 (with #1) First screen: paste an API token (stored in the Keychain), then a searchable contact
   list, then a contact page with outgoing and incoming relationships, including unlinked people
   and their birthdays. Endpoints: `GET /contacts`, `/contacts/:id/relationships`,
   `/contacts/:id/incoming-relationships`. Reference: `docs/meerkat-api-1.8.0.md`.
2. `[pstack]` Design the offline cache: a full refresh, because Meerkat 1.8.0 has no change feed.
3. `[session]` Probe Jason's server for the open questions in section 9 of the API reference.
   Needs the Bitwarden access token in the session environment.

## Holds
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- Password sign-in that creates an API token (`POST /login`, then `POST /api-tokens` with the
  session cookie) is read from the source, not tested.
