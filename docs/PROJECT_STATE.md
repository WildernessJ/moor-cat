# Project State — Moor Cat

_Last updated: 2026-12-20_

## Live now
- Nothing is released. The GitHub repo is public (Jason, 2026-12-19); #29 stays open until 1.0
  is submitted. Goals: `docs/GOALS.md`.
- CI (#119, PR #135, merged 2026-12-19): `.github/workflows/test.yml` on the `xcode-27` runner
  (Xcode 27.3, XcodeGen 2.49.1) checks for project drift, then runs `make test-build` and
  `make test` on each pull request and push to `main`. Its check is named `test`; a failing test
  turned it red on PR #135.
- Ruleset "Main" on `main` (Jason, 2026-12-20): pull request with 0 approvals, squash only,
  linear history, the `test` check from GitHub Actions required, no deletion or force push.
  Repository admin bypasses always, so checkpoint commits go straight to `main`, and an admin
  merge can skip a red `test` (convention, not enforced).
- Editable, each checked by Jason on the phone in Moor Cat Dev: notes (#77), reminders (#78),
  activities (#79), contacts (#80), relationships (outgoing ties only, #81), jobs (#82; a save
  patches the contact's four job fields with a port of Meerkat's `MostRecentOpenEntry`), profile
  photo change (#83).
- Contact delete (#122, PR #127, merged 2026-12-18): Delete Contact in the contact editor, behind
  a confirmation built from Meerkat 1.8.0's `DeleteContactCascade`. `Directory.removingPerson`
  patches the snapshot: other contacts' relationships stay unlinked, activities stay without the
  contact, and its saved photo goes at once (`PhotoStore.forget`). live-check writes passed on the
  dev server. Jason checked it on the phone in Moor Cat Dev (2026-12-18, Aiko Müller, contact 105):
  the page closed, search showed 2 of 3 Aiko Müllers, and Bjørn Lefèvre's Partner row was unlinked.
- Photo crop (#113, PR #115, merged 2026-12-13): after `PhotosPicker`, a "Move and Scale" screen
  (pan, pinch-zoom, circle mask) picks the square; `PhotoCrop` keeps it inside the picture and
  holds at least 400 source pixels. live-check writes passed on the dev server; Jason checked it
  on the phone in Moor Cat Dev (2026-12-13).
- Reminders tab badge (#61, PR #116, merged 2026-12-13): counts reminders overdue or due today;
  one day clock in `RootView` feeds the badge and the Reminders and Birthdays tabs. The live UI
  test showed 36 on the dev server, the same count as `GET /reminders`. Jason checked it on the
  phone in Moor Cat Dev (2026-12-13).
- Everything else is read-only apart from sign-in and sign-out. Tabs: Contacts, Birthdays,
  Reminders and Journal, plus Settings, an offline snapshot and password or token sign-in.
- Thumbnails as paths (#118, PR #121, merged 2026-12-18; ADR-0015): the app reads 1.8.0's data
  URLs and the paths on upstream `main`, and fetches paths after each refresh, paced under the
  rate limit. Checked on a Meerkat built from `main` with a copy of the dev data: live-check
  fetched 295 paths; the app fetched 297 with no 429. Jason checked it on the phone in Moor Cat
  Dev (2026-12-18): 295 thumbnails in about 3.5 minutes, no 429, a note saved during the fill,
  and a relaunch sent no thumbnail requests.
- Supported Meerkat: 1.8.0 and later (ADR-0012). Snapshot format is 13.
- Debug builds are a separate app, Moor Cat Dev (`org.holdy.moorcat.dev`, PR #95).
- Birthday reminders (#123, PRs #128 and #129, merged 2026-12-18 and 2026-12-19): a birthday edit,
  the year alone included, moves the yearly birthday reminder, a cleared birthday deletes it, a
  Birthday Reminder switch on the contact page makes or deletes it, and the new-contact form has
  the same switch, all as Meerkat's web app does (`BirthdayReminder`, a port of its
  `birthdayReminder.ts`). live-check writes passed on the dev server. Jason checked each on the
  phone in Moor Cat Dev (2026-12-18 and 2026-12-19).
- Archive (#124, PR #130, merged 2026-12-19): Archive Contact and Unarchive Contact on the contact
  page (`ContactArchiver`, `MeerkatClient.setArchived`). Archive asks first, because Meerkat 1.8.0
  deletes the contact's reminders and Unarchive does not restore them. A Show Archived switch in
  the Contacts filter menu lists archived contacts in A–Z order. live-check writes passed on the
  dev server. Jason checked the confirmation, the Reminders tab and the switch on the phone in
  Moor Cat Dev (2026-12-19).
- Skip (#125, PR #131, merged 2026-12-19): Skip beside Complete (swipe, menu, accessibility
  actions) on recurring reminders only, sent as `POST /reminders/:id/complete?skip=true`
  (`CompletionAction`). live-check writes passed on the dev server, with no completion record
  for a skip. Jason checked it on the phone in Moor Cat Dev (2026-12-19).
- Local HTTP (#132, PR #133, merged 2026-12-19; ADR-0017): `http://` only to a local-network
  or Tailscale host (`ServerURL.isLocal(host:)`), after a "Sign in without encryption?"
  warning; Settings shows "Not encrypted". ATS: `NSAllowsLocalNetworking` and one
  `NSExceptionDomains` entry for `100.64.0.0/10`. Jason checked on the phone in Moor Cat Dev
  (2026-12-19) against `http://<Unraid LAN IP>:7301`: the warning, sign-in, the list, Settings,
  and a public `http://` address refused.
- TestFlight (#18): build `20261220.1736` (commit `fa44885`, version 1.0.0, PR #144) is the 1.0
  build: build `20261220.1433` plus the version string, which App Store Connect matches to the
  1.0 version. Jason checked `20261220.1433` against his own server (2026-12-20); the new build
  needs only a launch and sign-in check.
- App Store paperwork is ready: export compliance (ADR-0006), privacy manifest and "Data Not
  Collected" (ADR-0010), the icon (`design/README.md`) and `PRIVACY.md`. The listing draft is on
  #28. Screenshots (6.9-inch, dev data, retaken 2026-12-13 with the badge) are only on Jason's
  Mac in `build/AppStoreShots/`. The test that takes them is not in the repo (#117).
- Dev server (#32, access in `CLAUDE.local.md`): 1,007 made-up contacts from `make seed-dev`.
  A full `make live-check` takes about 45 minutes; the last full run (2026-12-07) found 0 mismatches.

## Next up
Jason, 2026-12-18: march to the public 1.0 release, whatever upstream does (meerkat-crm#256
now names the app). Do the groups in order.
1. Submit: `[session]` #28 enter the listing and screenshots in App Store Connect (Jason; the
   privacy URL needs the public repo), submit the 1.0 build to App Review; `[session]` #120 tag
   that commit `v1.0.0` and make a GitHub release; `[session]` #29 closes with the submission. App Review signs in to a
   demo server (details only in `CLAUDE.local.md`); tear it down after approval.
2. After 1.0: `[session]` #126 parity groups B and C; `[session]` #117 commit the App Store
   screenshot test; `[session]` #85 when Meerkat releases; `[session]` #134 Settings last in
   the Contacts toolbar (low priority); `[session]` #138 live UI test and the new Save Password
   prompt; `[pstack]` #139 accessibility pass for the App Store
   label (low priority).
3. iOS integration after 1.0: `[pstack]` #143 widgets and `[pstack]` #142 App Intents first (they share
   the App Group and Keychain access group question); then `[pstack]` #140 Spotlight; `[session]` #141
   share a contact card.

## Holds
- Fork Meerkat: no (ADR-0014). Waits on an answer in meerkat-crm#256 to Jason's release
  request (2026-12-18). Trigger to reopen: no upstream merge or release by 2027-01-31.
- `[session]` #114 remove a profile photo: Meerkat 1.8.0 has no way to do it, in the API or the
  web app; waits on a release with `DELETE /contacts/:id/profile_picture`.
- `[session]` #85 new user-settable keys wait on the next Meerkat release (the thumbnail path is
  #118).
- `[session]` #90 (seed-dev diary text for journal notes) waits for the next dev reseed.
- OIDC sign-in waits on meerkat-crm#348. Until then OIDC accounts paste a token.
- Jason's own Meerkat use is on trial; it waits on meerkat-crm#345.

## Unverified
- The Reminders badge (#61) changing at local midnight in a running app.
- Live UI test flakes, not filed: the Maps step fails (`Failed to tap "detail-map"`) and stops
  the run; likely fix is `swipeDown()` before `scrollTo(address, app)`. The Settings Timeline
  switch once stayed off after its tap (2026-12-13) and failed the Notes and Timeline steps;
  the next two runs passed it.
- The 1.8.0 marker (`hide_empty_contact_fields`, PR #105) was never probed on a live 1.7 server.
- Large text: "New Journal No…" (#89), mid-word hyphens (#88), a long organization cut off in
  the job editor (PR #111, not filed). Timeline mode with editing on shows a "Notes" section
  holding only "Add Note" (#77).
- No live-check has run against Jason's real data, only phone spot checks (2026-12-07).
- App Review can still question ADR-0006 and ADR-0010.
- Linking a contact deleted elsewhere shows the relationship as gone until the next refresh.
- `make device` was not reachable over the VPN away from home (2026-12-05).
- Whether Jason's servers set `TRUSTED_PROXIES` (`docs/meerkat-api-1.8.0.md` §7). The image's own
  nginx sends every request to the backend from `127.0.0.1` (seen on the `main` build, 2026-12-18),
  so all clients of one server may share one rate-limit bucket.
- Contact delete (#122): no live UI test drives it, and the "Deleting…" row and the Birthdays and
  Reminders tabs after a delete were not looked at on the phone; unit tests cover the tabs' data.
- Live UI test: the Birthdays step expects a "Relationships" heading, so it fails on a day whose
  first birthday contact has none (2026-12-18). Not filed.
- Archive (#124): the failure alerts and the page closing after a 404 were not tried on the phone.
  The live UI test now uses the filter identifier `contact-filter` and has not run since.
- Contacts list: with Show Archived on, the subtitle does not say so (only the filled icon does),
  and archived contacts' thumbnails still download last. Not filed.
- Live-check writes leave 2 reminder completion records on the dev server's first unarchived
  contact each run: Meerkat 1.8.0's `DeleteReminder` keeps them. Not filed.
- Local HTTP (#132): no sign-in over Tailscale was tried, on the phone or the simulator; the
  ATS exception for `100.64.0.0/10` was measured only on the simulator.
