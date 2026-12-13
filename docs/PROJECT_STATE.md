# Project State — Moor Cat

_Last updated: 2026-12-12_

## Live now
- Nothing is released; the GitHub repo is private. Goals: `docs/GOALS.md`.
- Notes (#77), reminders (#78) and activities (#79, with participants) are editable. Jason
  checked each on his phone in Moor Cat Dev (2026-12-09 and 2026-12-11).
- Contacts are editable and can be created (#80, PR #106): every user-settable field, circles
  and custom fields, but not the four job fields (they mirror the current job). No delete
  (ADR-0011). live-check writes passed on the dev server; Jason checked it on his phone
  (2026-12-12).
- Relationships are editable (#81, PR #110): create, edit, link or unlink a contact, delete.
  Outgoing ties only; an incoming tie is edited from its owner's page. live-check writes passed
  on the dev server; Jason checked it on his phone in Moor Cat Dev (2026-12-12).
- Jobs are editable (#82, PR #111): create, edit, end (Current Job off, through PUT, not
  `POST …/end`) and delete. A save patches the contact's four job fields with a port of
  Meerkat's `MostRecentOpenEntry`; live-check matched it with the server after each write on the
  dev server; Jason checked it on his phone in Moor Cat Dev (2026-12-12).
- Profile photos can be changed (#83, PR #112): pick with `PhotosPicker` on the contact page,
  prepared on the phone (EXIF orientation applied, centre square, at most 400×400 JPEG) and
  uploaded as multipart. live-check uploads passed on the dev server; Jason checked it on his
  phone in Moor Cat Dev (2026-12-12). Removing a photo waits on a Meerkat release (see Holds).
- Everything else is read-only apart from sign-in and sign-out. Tabs: Contacts, Birthdays,
  Reminders and Journal, plus Settings, an offline snapshot and password or token sign-in.
- Supported Meerkat: 1.8.0 and later (ADR-0012, PR #105). Sign-in and refresh refuse a server
  whose `/users/me` has no `hide_empty_contact_fields`. Snapshot format is 12.
  Jason checked it on his phone in Moor Cat Dev (2026-12-12).
- Debug builds are a separate app, Moor Cat Dev (`org.holdy.moorcat.dev`, PR #95).
- TestFlight (#18): build `20261213.0147` (commit `683515b`, all editing) uploaded 2026-12-12;
  not yet checked on the phone. The phone's previous build is `20261210.1343` (`e0aafb7`).
- App Store paperwork is ready: export compliance (ADR-0006), privacy manifest and "Data Not
  Collected" (ADR-0010), the approved icon (`design/README.md`) and `PRIVACY.md`. The listing
  draft is on #28; no App Store app has the name. Screenshots (6.9-inch, dev data) are only on
  Jason's Mac in `build/AppStoreShots/` (gitignored); upload 01 to 06.
- Dev server (#32, access in `CLAUDE.local.md`): 1,007 made-up contacts (the live-check leftover "007" deleted 2026-12-12) from `make seed-dev`.
  A full `make live-check` takes about 45 minutes there; the last full run (2026-12-07) found 0
  mismatches.

## Next up
Every resource ADR-0011 lists is editable, except removing a photo (Holds). 1.0 is next.
1. Release: phone check of TestFlight build `20261213.0147`; `[session]` #28 enter the listing
   and screenshots in App Store Connect (privacy URL needs the public repo); `[session]` #29 make
   the repo public (after the Support purge, Holds), then submit 1.0.
2. After 1.0: `[session]` #61 badge on the Reminders tab counting overdue and due-today reminders.

## Holds
- #29 public repo waits on a GitHub Support ticket (opened 2026-12-12) to drop the pre-rewrite
  commits from 16 PR refs (#92 to #112). History was rewritten that day to remove a private
  hostname and the logo's C2PA data. Done when the old commit `8408b9b` answers 404 on GitHub;
  then delete the local pre-rewrite bundle beside the repo.
- OIDC sign-in waits on meerkat-crm#348. Until then OIDC accounts paste a token.
- `[session]` #85 waits on the next Meerkat release (`photo_thumbnail` as a path, new keys).
- `[session]` #90 (seed-dev diary text for journal notes) waits for the next dev reseed.
- Removing a profile photo waits on a Meerkat release with `DELETE /contacts/:id/profile_picture`
  (on Meerkat's main, not in 1.8.0; ADR-0011). No issue filed.
- Jason's own Meerkat use is on trial; it waits on meerkat-crm#345.

## Unverified
- The 1.8.0 marker (`hide_empty_contact_fields` in `/users/me`, PR #105) comes from Meerkat's
  source and unit-test stubs; no live 1.7 server was probed. Present on the dev server (1.8.0).
- Timeline mode with editing on shows a "Notes" section that holds only "Add Note" (#77).
- At `.accessibility5` the new journal note title shows "New Journal No…" (#89). Long names
  break mid-word with hyphens (#88).
- No live-check has run against Jason's real data, only phone spot checks (2026-12-07).
- App Review can still question ADR-0006 and ADR-0010.
- Live UI test: its Maps step fails (`Failed to tap "detail-map" … No matches found`, dev server
  2026-12-12). The address row is above the website row; after the Safari step the List has
  dropped it, and `scrollTo` only swipes up. Likely fix: `swipeDown()` before
  `scrollTo(address, app)`. Not filed. Its photo step misses about 1.4% of the time; it has no
  search step (#4).
- `make live-ui-test` has not run since PR #112 put the photo picker over the avatar; its
  `contact-photo-full` check should still find the photo.
- At accessibility sizes a long organization is cut off in the job editor's single-line field
  (PR #111). Not filed.
- Linking a contact deleted elsewhere since the last refresh: Meerkat's 404 "Related contact"
  maps to `.gone`, so the editor reports the relationship gone and hides it until the next
  refresh. Same mapping as activities. Not filed.
- `make device`: not reachable over the VPN away from home (2026-12-05).
- Whether Jason's servers set `TRUSTED_PROXIES` (else all clients share one rate-limit bucket,
  `docs/meerkat-api-1.8.0.md` §7). The container check needs Jason.
