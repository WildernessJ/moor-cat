# Project State — Moor Cat

_Last updated: 2026-12-03_

## Live now
- First screen merged (PR #3): sign-in with server URL and API token (Keychain only), searchable
  contact list, contact page with outgoing and incoming relationships. Design: ADR-0002. Nothing
  is released; the GitHub repo is still private.
- Offline cache merged (PR #9): the last downloaded directory is saved as an encrypted file and
  shown at launch, then refreshed. Design: ADR-0003.
- Goals confirmed (`docs/GOALS.md`): public, open-source (MIT, ADR-0001), read-only first, offline
  cache.

## Next up
1. `[session]` #5 Make a typed token in a UI test fail the build.

## Holds
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- No build has run on a phone yet (Jason has a paid developer account; install from Xcode).
  At the first install, low priority: sign in with AutoFill on and check that no "Save
  Password?" prompt appears (#6, fixed in PR #8 and verified only on the simulator). Then check
  that the phone reaches the server away from home. Then turn on Airplane Mode, open the app,
  and check that the saved contacts and the age banner show (PR #9 tested this only through
  `StubServer`).
- Before App Store release: confirm the export-compliance answer for CryptoKit encryption of
  local data (PR #9).
- The live UI test has no search step: the bottom search field took no focus in 2 of 6 runs (#4).
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced). A test-only credential store would remove the check.
- API facts the 2026-12-03 probe left open (section 9 of `docs/meerkat-api-1.8.0.md`): the
  server timezone (probably UTC), whether all clients share one rate-limit bucket, and
  `/contacts/circles` with no circles.
- Password sign-in that creates an API token (`POST /login`, then `POST /api-tokens` with the
  session cookie) is read from the source, not tested.
