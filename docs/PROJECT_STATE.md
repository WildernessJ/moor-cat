# Project State — Moor Cat

_Last updated: 2026-12-03_

## Live now
- PR #3 (open, not merged): first screen. Sign-in with server URL and API token (Keychain only),
  searchable contact list, contact page with outgoing and incoming relationships. Closes #2 and #1.
  Design: ADR-0002. Nothing is released; the GitHub repo is still private.
- Goals confirmed (`docs/GOALS.md`): public, open-source (MIT, ADR-0001), read-only first, offline
  cache.

## Next up
1. `[session]` Finish PR #3: fix the live UI test's text replacement (tap the field's right edge so
   the cursor is at the end before deleting), run `make live-ui-test` until it passes, then merge.
2. `[pstack]` Offline cache: save the `Directory` snapshot to disk and load it at launch (ADR-0002).
3. `[session]` Probe Jason's server for the open questions in section 9 of the API reference.

## Holds
- PR #3 waits on a passing `make live-ui-test` run.
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- The contact page and tapping through to a linked relative have not been seen on the simulator
  with real data. `make live-check` proved the data behind them (0 mismatches, 103 contacts).
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced). A test-only credential store would remove the check.
- Password sign-in that creates an API token (`POST /login`, then `POST /api-tokens` with the
  session cookie) is read from the source, not tested.
