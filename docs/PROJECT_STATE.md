# Project State — Moor Cat

_Last updated: 2026-12-10_

## Live now
- Nothing is released; the GitHub repo is private. Goals: `docs/GOALS.md`.
- Notes are editable (#77, PR #87, ADR-0011): create, edit and delete on a contact page and in
  the Journal, through the shared write layer the next editing issues reuse. Checked on the dev
  server (1.8.0) and a throwaway 1.6.0 server with `MEERKAT_ALLOW_WRITES=1 make live-check`. Jason
  checked add, edit, delete, the conflict alert and large text on his phone (2026-12-09).
- Since then, checked by Jason on his phone in Moor Cat Dev (2026-12-10): "New Journal Note"
  wording (#89, PR #92); the Journal tab always shows, and Settings switches hide Reminders,
  Birthdays and Journal (#91, PR #93); names as First "Nickname" Last, sorted by first name
  (#88, PR #94).
- Debug builds are a separate app, Moor Cat Dev (`org.holdy.moorcat.dev`, PR #95). The app
  explains local network access to iOS (`NSLocalNetworkUsageDescription`, PR #96).
- Everything else is read-only apart from sign-in and sign-out. It has these tabs: Contacts (search,
  circle filter, contact page), Birthdays, Reminders and Journal. It also has Settings, an
  offline snapshot, password or token sign-in, and support for Meerkat 1.5.0 and later
  (ADR-0002 to ADR-0005, ADR-0007 to ADR-0009). Jason checked every merged feature on his
  phone, through #84 (PR #86, 2026-12-09).
- TestFlight (#18): record `org.holdy.moorcat`, version 0.1.0, internal group. Build
  `20261208.2056` (commit `ccbcad2`, through #26) was processing when last seen. Jason's iPhone
  has `20261206.2223` beside Moor Cat Dev. Neither build has #27 (privacy manifest), #47
  (Timeline), notes editing or the work above. The next upload is due now.
- App Store paperwork is ready: export compliance (ADR-0006), privacy manifest and "Data Not
  Collected" (ADR-0010), and the approved icon (`design/README.md`).
- Dev server (#32, access in `CLAUDE.local.md`): 1,008 made-up contacts from `make seed-dev`.
  `make live-check` takes about 45 minutes there. The last full run (2026-12-07) found 0
  mismatches.

## Next up
The App Store release waits until the app edits every resource it shows (ADR-0011, #76).
TestFlight builds go on as before.
7. Editing, part 1: `[pstack]` #78 reminders.
8. Editing, part 2: `[pstack]` #79 activities, `[pstack]` #80 contact fields and new contacts.
9. Editing, part 3: `[pstack]` #81 relationships, `[pstack]` #82 employment history,
   `[pstack]` #83 profile photo.
10. Badge: **Decide first** `[session]` #61 overdue badge on the Reminders tab, after some days
    of use on real data.
11. Release: **Decide first** `[session]` #28 listing (needs a privacy policy URL),
    **Decide first** `[session]` #29 public repo and submission.

## Holds
- OIDC sign-in waits on meerkat-crm#348, a native-app flow that ends with an API token. Until
  then OIDC accounts paste a token.
- #85 waits on the next Meerkat release: `main` sends `photo_thumbnail` as a path, which the app
  reads as no thumbnail, and adds user-settable keys. Read from `main`, 2026-12-09.
- Jason's own Meerkat use is on trial. It waits on meerkat-crm#345, a CardDAV bug, not this API.

## Unverified
- The empty Journal page (#91) is not seen on the phone: the dev account has journal notes, and
  Jason's account is on the old TestFlight build. It waits for the next TestFlight build.
- At `.accessibility5` the new journal note title shows "New Journal No…" (#89). Long names
  break mid-word with hyphens, more often now that names carry the nickname (#88).
- #90 (seed-dev diary text for journal notes) waits for the next dev reseed.
- Reload after a conflict discards the draft; Jason checked and accepted it (2026-12-09).
- Build `20261208.2056` has not been seen in TestFlight or on the phone.
- No live-check has run against Jason's real data, only phone spot checks (2026-12-07).
- App Review can still question ADR-0006 (CryptoKit read as OS encryption) and ADR-0010 ("Data
  Not Collected" for a server the user runs). Apple has not ruled on either.
- Midnight: an open contact page keeps old overdue marks until it redraws. Nobody has seen the
  Reminders tab change at midnight in the running app.
- Notes from the same day: the app orders by id; Meerkat's web UI keeps fetch order, so the two
  can differ.
- Meerkat 1.5.0 to 1.6.x were not run, only read from the source (1.5.0 has no image).
- Tests: no test separates PhotoStore's write gate from download cancellation
  (`noWriteAfterClose` passes without the gate). The live UI test takes about 6 minutes. Its
  photo step misses about 1.4% of the time, its Maps step failed once (Maps did not come to the
  front in 15 s; the rerun passed, 2026-12-09), it has no search step (#4), and its Timeline step
  checks only the rows on screen.
- `make device`: not reachable over the VPN away from home (2026-12-05). The Developer Mode
  message and the case with several phones are untested.
- Open API facts (`docs/meerkat-api-1.8.0.md` §9): the server timezone, and whether all clients
  share one rate-limit bucket.
