# Project State — Moor Cat

_Last updated: 2026-12-03_

## Live now
- PR #3 (open, not merged): first screen. Sign-in with server URL and API token (Keychain only),
  searchable contact list, contact page with outgoing and incoming relationships. Closes #2 and #1.
  Design: ADR-0002. Nothing is released; the GitHub repo is still private.
- Goals confirmed (`docs/GOALS.md`): public, open-source (MIT, ADR-0001), read-only first, offline
  cache.

## Next up
1. `[session]` Finish PR #3: the live UI test is flaky. Its search field sometimes takes no
   keyboard focus (2 of 6 runs). The run with the cursor fix passed every app step; only
   cleanup failed, and a later fix closes the search before sign-out. Make the search step
   reliable, get one green `make live-ui-test`, then merge.
2. `[pstack]` Offline cache: save the `Directory` snapshot to disk and load it at launch (ADR-0002).
3. `[session]` Probe Jason's server for the open questions in section 9 of the API reference.

## Holds
- PR #3 waits on a passing `make live-ui-test` run.
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- `make live-ui-test` has never passed in full. One run passed sign-in, list, search, contact
  page and tap-through on real data (screenshots read 2026-12-03); its sign-out cleanup failed.
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced). A test-only credential store would remove the check.
- Password sign-in that creates an API token (`POST /login`, then `POST /api-tokens` with the
  session cookie) is read from the source, not tested.
