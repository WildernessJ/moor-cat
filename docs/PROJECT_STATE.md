# Project State — Moor Cat

_Last updated: 2026-12-04_

## Live now
- Nothing is released; the GitHub repo is still private. Goals: `docs/GOALS.md` (public,
  open-source under MIT per ADR-0001, read-only first, offline cache).
- The app signs in with a server URL and API token (Keychain only), searches contacts and shows
  outgoing and incoming relationships (ADR-0002). It saves the last download as an encrypted file
  and shows it offline (ADR-0003). The contact page shows every contact field the account enables,
  from the snapshot (#12, PR #35, ADR-0004), and the contact's jobs in Meerkat's order under
  Employment History (#13, PR #38). The contact header shows the full photo, kept sealed on disk
  for offline use (#14, PR #40, ADR-0005). A phone row's long-press menu offers Message and
  FaceTime beside Copy, and an email row's offers FaceTime (#36, PR #41). Snapshot file format version 4. Jason chose on 2026-12-04 to
  keep the Work section, although it repeats the current job's organization and title.
- Installed on Jason's iPhone 17 Pro with `make device` (build of PR #41, 2026-12-04). Jason looked
  at Employment History on the PR #38 build. On the #12 build he checked his real contacts: call, mail and Maps
  links work, empty fields are hidden.
- Dev Meerkat server (#32), seeded by `make seed-dev` (#33): 1,008 made-up contacts. Use it for
  live checks; its access is in `CLAUDE.local.md`.

## Next up
Plan to 1.0, approved by Jason 2026-12-04: the snapshot holds contact details (ADR-0004),
TestFlight starts after group 3, and password sign-in is in 1.0.
3. History: `[pstack]` #15 notes, `[pstack]` #16 activities, `[pstack]` #17 reminders.
4. TestFlight: **Decide first** `[session]` #19 export compliance, then `[session]` #18 first build.
5. Screens: `[pstack]` #20 birthdays, `[pstack]` #21 upcoming reminders, `[session]` #22 circle
   filter, `[pstack]` #23 journal, `[pstack]` #42 settings with the maps app choice.
6. Sign-in and errors: **Decide first** `[pstack]` #24 password sign-in, `[session]` #25 feature
   detection, `[session]` #26 rate limit and unreachable messages.
7. Release: `[session]` #27 privacy manifest, **Decide first** `[session]` #28 icon and listing,
   **Decide first** `[session]` #29 public repo and submission.

## Holds
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- Full photos on the phone (PR #40): a contact page with a picture shows the full photo, and after
  airplane mode the same page still shows it. Seen only on the simulator against the dev server.
- Message and FaceTime on the phone (PR #41): each opens its app with the right number or address.
  The simulator test checks only that the menu shows them.
- No test tells PhotoStore's write gate apart from download cancellation: removing the gate still
  passes `noWriteAfterClose`. The gate covers the short window between a finished download and
  its write.
- The live UI photo step finds no photo in the first 12 rows about 1.4% of the time (estimate,
  about 30% of seeded contacts have one).
- With two current jobs, Meerkat copies the one with the latest start into the Work fields. That
  this is the first job under Employment History is read from the source, not seen on data.
- ADR-0004 derives activity participants by grouping activity ids across contacts. Read from
  Meerkat's source only; the first check against real activities is #16, on the dev server.
- The refresh needs every Meerkat 1.8.0 contact key; an older server fails it. #25 covers this.
- Reaching the server away from home without the VPN is untested.
- `make device`: the Developer Mode message and the several-phones case are untested.
- The live UI test has no search step: the bottom search field took no focus in 2 of 6 runs (#4).
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced). A test-only credential store would remove the check.
- API facts still open (section 9 of `docs/meerkat-api-1.8.0.md`): the server timezone (probably
  UTC), whether all clients share one rate-limit bucket, and `/contacts/circles` with no circles.
