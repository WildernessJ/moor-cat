# Project State — Moor Cat

_Last updated: 2026-12-09_

## Live now
- Nothing is released; the GitHub repo is still private. Goals: `docs/GOALS.md` (public,
  open-source under MIT per ADR-0001, App Store only once it edits, offline cache).
- The app signs in with a server URL and API token (Keychain only), searches contacts and shows
  outgoing and incoming relationships (ADR-0002). It saves the last download as an encrypted file
  and shows it offline (ADR-0003). The contact page shows every contact field the account enables
  (ADR-0004), Employment History in Meerkat's order, the full photo (sealed on disk, ADR-0005),
  the contact's reminders by date with recurrence, Email and Flexible, and overdue marks (#17,
  PR #49 and its follow-up), activities
  with the other participants as links (#16, PR #48), and notes (#15, PR #46). Activities and
  notes are newest first. All three show the UTC day, as Meerkat's web UI does. Phone rows offer Message and FaceTime in the long-press menu; email rows offer no FaceTime (#44,
  PR #54: iOS starts no call from an email FaceTime link). Snapshot file format
  version 11.
- Circle filter (#22, PR #65): a toolbar menu narrows the contact list to one circle, built from
  the snapshot's non-archived contacts. Relationship rows show the gender ("Child · Female"),
  hidden with the gender field off. The snapshot keeps circles and relationship gender.
  Jason checked the filter, the gender on rows, and the gender field off on his phone
  (2026-12-07, `make device` build).
- The contact page header shows the contact's circles on one line, in Meerkat's order; no line
  when there are none (#66, PR #70). Meerkat's web UI shows them in the header whatever the
  field settings. The live UI test checks the line on the dev server. Jason checked a contact
  with circles, one without, and the largest text size on his phone (2026-12-08, `make device`
  build).
- Birthdays tab (#20, PR #59, ADR-0007): every birthday once over the coming year, worked out
  from the snapshot, with unlinked relatives ("Child of …") and Feb 29 on Mar 1 in common years.
  With the birthday field off in Meerkat there is no Birthdays tab. Jason checked both on his
  phone (2026-12-06, `make device` build).
- With the birthday field off, the contact page hides relatives' birthdays too (#60, PR #63),
  unlike Meerkat's web UI. Jason checked it on his phone (2026-12-07).
- Reminders tab (#21, PR #62): every reminder in the snapshot, in sections Overdue (oldest
  first), Today, then by month; a tap opens the contact. It always shows, so the tab bar is now
  permanent (ADR-0007 addendum). Jason checked the list, a tap into a contact, Copy, and the
  row at his text size, and the switch to Contacts when the birthday field goes off, on his
  phone (2026-12-07, `make device` build); the TestFlight build
  predates it.
- Journal tab (#23, PR #67, ADR-0008): Meerkat's notes with no contact, newest first, kept in the
  snapshot so it works offline. On-device search (the field shows after a pull-down) and a full-note
  page. The tab shows only when the account has a journal note (ADR-0007 addendum), so Jason's
  real server, with 0 journal notes, shows no Journal tab. Jason checked the list, a full note,
  search, his text size, offline, and no tab on his real server on his phone (2026-12-07,
  `make device` build).
- Password sign-in (#24, PR #71): username or email and password create an API token named
  "Moor Cat <date> <time>"; only that token is kept, and Sign Out revokes it (the app's first
  writes to Meerkat). Pasting a token stays, for OIDC accounts; a pasted token is never revoked.
  Live-checked on the dev server with the test user `moorcat-signin` (its password is in
  `CLAUDE.local.md`'s secret): live-check and both live UI tests passed (2026-12-08). Jason
  checked it on his phone against his real server: a pasted token kept after Sign Out, password
  sign-in, Save Password, the new token in Meerkat's settings, and that token revoked on Sign Out
  (2026-12-08, `make device` build).
- Settings (#42, PR #69): a gear on Contacts opens a sheet with the server, last update, Sign Out,
  the maps app for addresses (installed apps only, Apple Maps when the chosen one is gone) and
  About. It replaces the account menu. The choice is a device preference (UserDefaults).
  Jason checked addresses opening in Waze and Google Maps, the choice kept across launches, and
  the fallback to Apple Maps on his phone (2026-12-07, `make device` build).
- Server versions (#25, PR #72, ADR-0009): Meerkat 1.5.0 and later. On 1.5.0 to 1.7.x the app
  works without job history and the deceased fields, and Settings says so in one line; an older
  server gets "Moor Cat needs Meerkat 1.5.0 or later" at sign-in and refresh. Checked on
  throwaway 1.7.0 and 1.4.1 servers (live-check and the app on the simulator) and on the dev
  server (live UI test, password sign-in), 2026-12-08. Nothing new shows on a 1.8.0 server.
- Error messages (#26, PR #73): an unreachable server keeps the saved contacts and names the
  likely cause by error code: offline, name not found, or no answer. The last two say a server
  reachable only at home or through a VPN needs that connection first. After a 429, the app
  starts no refresh by itself for a minute; a pull or Try Again still goes out. Every tab shows
  the error and Try Again on a failed first load. Checked on the simulator (unresolvable name,
  silent private IP) and with the live UI test on dev. Jason checked on his phone: every tab's
  error and Try Again on a first launch offline, Airplane Mode and VPN-off away from home with
  the saved contacts, recovery with the VPN on, and no Settings line on his 1.8.0 server
  (2026-12-08, `make device` build).
- Timeline setting (#47, PR #75): Settings > Contact Page > Timeline (off by default, key
  `contact-history-layout`) shows a contact's notes and activities as one "Timeline" list in
  Meerkat's web order: date newest first, a note before an activity on the same date, then the
  higher id. Reminder completions, which Meerkat's timeline also shows, are not fetched. Live UI
  test passed on dev (2026-12-08). Jason checked it on his phone: off as before, on as one
  newest-first Timeline, the choice kept across launches, and the largest text size (2026-12-08,
  `make device` build).
- Export compliance is settled (ADR-0006, PR #45): `ITSAppUsesNonExemptEncryption = NO`, no App
  Store in France for now, no BIS annual report. App Store Connect asked no encryption questions
  for the first build.
- TestFlight (#18): App Store Connect record "Moor Cat", `org.holdy.moorcat`, version 0.1.0,
  internal group with automatic distribution. Build `20261208.2056` (commit `ccbcad2`, all of
  `main` through #26) uploaded 2026-12-08 after two earlier tries got a 500 from App Store
  Connect; it was processing when last seen. The earlier build `20261206.2223` is on Jason's
  iPhone 17 Pro. Upload with `make testflight`. TestFlight builds expire after 90 days. The
  privacy manifest (#27) came after this build.
- Privacy (#27, PR #74, ADR-0010): `PrivacyInfo.xcprivacy` declares no tracking, no
  collected data, and UserDefaults with `CA92.1` only. The App Store label answer is "Data Not
  Collected"; Jason accepted ADR-0010 (2026-12-08).
- The app icon is the full badge on black, with a dark-mode version on a
  transparent background (`design/README.md`); Jason approved both on the phone.
- Dev Meerkat server (#32), seeded by `make seed-dev` (#33): 1,008 made-up contacts, 1,448
  contact notes, 302 activities, 151 reminders. Use it for live checks; its access is in `CLAUDE.local.md`. `make live-check`
  takes about 45 minutes there (4 requests per contact at the rate limit). Last full run
  2026-12-07, with the journal check (PR #67): 1,008 contacts, 84 journal notes, 0 mismatches.

## Next up
The App Store release waits until the app edits every resource it shows (ADR-0011, accepted
2026-12-09, #76). TestFlight builds go on as before.
8. Editing, part 1: `[pstack]` #77 notes (builds the shared write layer), `[pstack]` #78
   reminders.
9. Editing, part 2: `[pstack]` #79 activities, `[pstack]` #80 contact fields and new contacts.
10. Editing, part 3: `[pstack]` #81 relationships, `[pstack]` #82 employment history,
    `[pstack]` #83 profile photo.
11. Badge: **Decide first** `[session]` #61 overdue badge on the Reminders tab (decide after some
    days of using the tab on real data).
12. Release, after editing: **Decide first** `[session]` #28 listing (icon approved in #57;
    needs a privacy policy URL, ADR-0010), **Decide first** `[session]` #29 public repo and
    submission.

## Holds
- OIDC sign-in waits on meerkat-crm#348 (filed by Jason 2026-12-08): a sign-in flow for native
  apps that ends with an API token. Until then OIDC accounts paste a token.
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- Settings at the largest text sizes: the Server value wraps with false hyphens
  ("dev-meerkat.exam-ple.org", seen in a rendered snapshot). Not filed.
- Jason checked reminders, activities, notes, a web-made note, VoiceOver, the largest text size
  and cellular with VPN on his phone (2026-12-06) on dev-server contacts, then spot-checked his
  real server (2026-12-07). Only a spot check: no live-check has run against his real data.
- A contact page left open across local midnight keeps its old overdue marks until it redraws.
- Same-day notes: the app orders ties by id, newest first. Meerkat's web timeline keeps fetch
  order, so two web notes from the same day can appear in the other order there.
- ADR-0010's "Data Not Collected" rests on reading Apple's definition of "collect": Apple has no
  statement about a server the user runs. App Review may read it more widely.
- The live UI Timeline step checks the "Activities" and "Notes" headers are absent only on the
  screen where it found the rows; XCUITest sees on-screen rows only.
- Build `20261208.2056`: not yet seen in TestFlight or on the phone.
- ADR-0006 rests on reading CryptoKit as encryption within the OS; Apple has not said so. App
  Store Connect skipped the encryption questions for the first build; App Review may still ask.
- No test tells PhotoStore's write gate apart from download cancellation: removing the gate still
  passes `noWriteAfterClose`.
- The live UI photo step finds no photo in the first 12 rows about 1.4% of the time (estimate).
- With two current jobs, Meerkat copies the one with the latest start into the Work fields. That
  this is the first job under Employment History is read from the source, not seen on data.
- Meerkat 1.5.0 to 1.6.x were not run, only read from the source: 1.5.0 has no published image.
- A Meerkat release after 1.8.0 that removes or renames a key the app reads still fails the
  refresh with "couldn't be read" (ADR-0009 consequences).
- Reminders tab (PR #62): the change at midnight was not seen in the running app.
- `make device` over Jason's VPN, away from home: the phone was not reachable (2026-12-05).
- `make device`: the Developer Mode message and the several-phones case are untested.
- The live UI test now takes about 6 minutes (PR #62).
  One earlier branch run failed when Maps took more than 15 s to come to the front; the map then showed.
- The live UI test has no search step: the bottom search field took no focus in 2 of 6 runs (#4).
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced).
- API facts still open (section 9 of `docs/meerkat-api-1.8.0.md`): the server timezone (probably
  UTC), whether all clients share one rate-limit bucket, and `/contacts/circles` with no circles.
