# Project State — Moor Cat

_Last updated: 2026-12-03_

## Live now
- First screen merged (PR #3): sign-in with server URL and API token (Keychain only), searchable
  contact list, contact page with outgoing and incoming relationships. Design: ADR-0002. Nothing
  is released; the GitHub repo is still private.
- Goals confirmed (`docs/GOALS.md`): public, open-source (MIT, ADR-0001), read-only first, offline
  cache.

## Next up
1. `[pstack]` Offline cache: save the `Directory` snapshot to disk and load it at launch (ADR-0002).
2. `[session]` Probe Jason's server for the open questions in section 9 of the API reference.
3. `[session]` #5 Make a typed token in a UI test fail the build.

## Holds
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- No build has run on a phone yet (Jason has a paid developer account; install from Xcode).
  At the first install, low priority: sign in with AutoFill on and check that no "Save
  Password?" prompt appears (#6, fixed in PR #8 and verified only on the simulator). Then check
  that the phone reaches the server away from home.
- The live UI test has no search step: the bottom search field took no focus in 2 of 6 runs (#4).
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced). A test-only credential store would remove the check.
- Password sign-in that creates an API token (`POST /login`, then `POST /api-tokens` with the
  session cookie) is read from the source, not tested.
