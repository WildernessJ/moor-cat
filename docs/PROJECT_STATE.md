# Project State — Moor Cat

_Last updated: 2026-12-04_

## Live now
- First screen merged (PR #3): sign-in with server URL and API token (Keychain only), searchable
  contact list, contact page with outgoing and incoming relationships. Design: ADR-0002. Nothing
  is released; the GitHub repo is still private.
- Offline cache merged (PR #9): the last downloaded directory is saved as an encrypted file and
  shown at launch, then refreshed. Design: ADR-0003.
- Goals confirmed (`docs/GOALS.md`): public, open-source (MIT, ADR-0001), read-only first, offline
  cache.
- First phone install on 2026-12-04 (Debug build, iPhone 17 Pro, iOS 27.2.1). Jason did the three
  phone checks, and all three passed:
  - With Passwords on as an AutoFill source, sign-in showed no "Save Password?" prompt. The #6
    fix (PR #8) works on a phone.
  - The phone reached the server over cellular through Jason's VPN to his home network.
  - With no network, the saved contacts and the age banner showed after a failed refresh. They
    also showed at launch after a force-quit in Airplane Mode (PR #9).

- Dev Meerkat server (#32), seeded by `make seed-dev` (#33) with 1,008 made-up contacts, 302
  activities, 151 reminders and notes. Use it for live checks; its access is in `CLAUDE.local.md`.

## Next up
Plan to 1.0, approved by Jason 2026-12-04: the snapshot holds contact details (#11), TestFlight
starts after group 3, and password sign-in is in 1.0.
2. Contact page: `[pstack]` #12 all fields, `[pstack]` #13 employment, `[pstack]` #14 pictures.
3. History: `[pstack]` #15 notes, `[pstack]` #16 activities, `[pstack]` #17 reminders.
4. TestFlight: **Decide first** `[session]` #19 export compliance, then `[session]` #18 first build.
5. Screens: `[pstack]` #20 birthdays, `[pstack]` #21 upcoming reminders, `[session]` #22 circle
   filter, `[pstack]` #23 journal.
6. Sign-in and errors: **Decide first** `[pstack]` #24 password sign-in, `[session]` #25 feature
   detection, `[session]` #26 rate limit and unreachable messages.
7. Release: `[session]` #27 privacy manifest, **Decide first** `[session]` #28 icon and listing,
   **Decide first** `[session]` #29 public repo and submission.

## Holds
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- Reaching the server away from home without the VPN is untested. If the server's name resolves
  only inside the home network, the app needs the VPN.
- The live UI test has no search step: the bottom search field took no focus in 2 of 6 runs (#4).
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced). A test-only credential store would remove the check.
- API facts the 2026-12-03 probe left open (section 9 of `docs/meerkat-api-1.8.0.md`): the
  server timezone (probably UTC), whether all clients share one rate-limit bucket, and
  `/contacts/circles` with no circles.
