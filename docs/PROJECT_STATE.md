# Project State — Moor Cat

_Last updated: 2026-12-02_

## Live now
- Scaffold only, with the app icon from `design/logo-source.jpg`: an empty SwiftUI app (`Moor Cat`,
  `org.holdy.moorcat`, iOS 26+, iPhone) and a one-test Swift Testing target. `make build` and
  `make test` pass on the iOS 27.2 simulator (2026-12-02).
- Goals confirmed (`docs/GOALS.md`): public, open-source (MIT, ADR-0001), read-only first, offline
  cache. The GitHub repo is still private.

## Next up
1. `[session]` Map the read-only API surface from Meerkat's source and the 1.8.0 server
   (`docs/openapi.json` covers notes only); pick the first screen.
2. `[pstack]` Design the offline cache and the sign-in methods (password, OIDC, API token).

## Holds
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- The route count (about 110) comes from `backend/routes/routes.go` on Meerkat's `main`, not from
  the 1.8.0 tag that Jason's server runs.
