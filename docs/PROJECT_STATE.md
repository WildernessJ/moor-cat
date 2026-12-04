# Project State — Moor Cat

_Last updated: 2026-12-04_

## Live now
- Nothing is released; the GitHub repo is still private. Goals: `docs/GOALS.md` (public,
  open-source under MIT per ADR-0001, read-only first, offline cache).
- The app signs in with a server URL and API token (Keychain only), searches contacts and shows
  outgoing and incoming relationships (PR #3, ADR-0002). It saves the last download as an
  encrypted file and shows it offline (PR #9, ADR-0003).
- Installed on Jason's iPhone 17 Pro (iOS 27.2.1) with `make device`. Phone checks passed on
  2026-12-04: no "Save Password?" prompt (#6), server reached over cellular through Jason's VPN,
  saved contacts shown in Airplane Mode.
- Dev Meerkat server (#32), seeded by `make seed-dev` (#33): 1,008 made-up contacts, 302
  activities, 151 reminders, notes, jobs and pictures. Use it for live checks; its access is in
  `CLAUDE.local.md`. `make live-check` on it: 0 mismatches.
- ADR-0004 (accepted): the snapshot will hold each contact's details; edits never start from it.

## Next up
Plan to 1.0, approved by Jason 2026-12-04: the snapshot holds contact details (ADR-0004),
TestFlight starts after group 3, and password sign-in is in 1.0.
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
- ADR-0004 derives activity participants by grouping activity ids across contacts. Read from
  Meerkat's source only; the first check against real activities is #16, on the dev server.
- ADR-0004 shows fields per `enabled_contact_fields` and always hides empty ones. Jason has not
  confirmed these two calls.
- Reaching the server away from home without the VPN is untested. If the server's name resolves
  only inside the home network, the app needs the VPN.
- `make device`: the Developer Mode message and the several-phones case are untested.
- The live UI test has no search step: the bottom search field took no focus in 2 of 6 runs (#4).
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced). A test-only credential store would remove the check.
- API facts still open (section 9 of `docs/meerkat-api-1.8.0.md`): the server timezone (probably
  UTC), whether all clients share one rate-limit bucket, and `/contacts/circles` with no circles.
