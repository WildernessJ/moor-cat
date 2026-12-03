# Project State — Moor Cat

_Last updated: 2026-12-03_

## Live now
- First screen merged (PR #3): sign-in with server URL and API token (Keychain only), searchable
  contact list, contact page with outgoing and incoming relationships. Design: ADR-0002. Nothing
  is released; the GitHub repo is still private.
- Goals confirmed (`docs/GOALS.md`): public, open-source (MIT, ADR-0001), read-only first, offline
  cache.

## Next up
1. `[session]` #6 The first two taps after sign-in are lost. Possibly user-facing.
2. `[pstack]` Offline cache: save the `Directory` snapshot to disk and load it at launch (ADR-0002).
3. `[session]` Probe Jason's server for the open questions in section 9 of the API reference.
4. `[session]` #5 Make a typed token in a UI test fail the build.

## Holds
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- #6 on a phone: does the first tap on a contact after sign-in open it? The simulator loses
  the first two taps. `make live-ui-test` passes (3 runs, PR #7) only because it spends those
  taps on the navigation bar.
- The live UI test has no search step: the bottom search field took no focus in 2 of 6 runs (#4).
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced). A test-only credential store would remove the check.
- Password sign-in that creates an API token (`POST /login`, then `POST /api-tokens` with the
  session cookie) is read from the source, not tested.
