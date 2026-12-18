# Project State — Moor Cat

_Last updated: 2026-12-18_

## Live now
- Nothing is released; the GitHub repo is private. Goals: `docs/GOALS.md`.
- Editable, each checked by Jason on the phone in Moor Cat Dev: notes (#77), reminders (#78),
  activities (#79), contacts with create but no delete (#80, ADR-0011), relationships (outgoing
  ties only, #81), jobs (#82; a save patches the contact's four job fields with a port of
  Meerkat's `MostRecentOpenEntry`), profile photo change (#83).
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
- Supported Meerkat: 1.8.0 and later (ADR-0012). Snapshot format is 12.
- Debug builds are a separate app, Moor Cat Dev (`org.holdy.moorcat.dev`, PR #95).
- TestFlight (#18): build `20261213.2308` (commit `8f5442b`) is on the phone, with the photo crop
  and the Reminders badge. Jason checked it on 2026-12-13: crop, badge, sign-in, an edit, and the
  token survives a force-quit and relaunch.
- App Store paperwork is ready: export compliance (ADR-0006), privacy manifest and "Data Not
  Collected" (ADR-0010), the icon (`design/README.md`) and `PRIVACY.md`. The listing draft is on
  #28. Screenshots (6.9-inch, dev data, retaken 2026-12-13 with the badge) are only on Jason's
  Mac in `build/AppStoreShots/`. The test that takes them is not in the repo (#117).
- Dev server (#32, access in `CLAUDE.local.md`): 1,007 made-up contacts from `make seed-dev`.
  A full `make live-check` takes about 45 minutes; the last full run (2026-12-07) found 0 mismatches.

## Next up
Jason, 2026-12-13: keep building while the GitHub Support ticket (Holds) is open. Whatever is
merged when it clears ships in 1.0; work still open waits for 1.1.
1. Release: `[session]` #29 make the repo public (the Support purge is done); `[session]` #28
   enter the listing and screenshots in App Store Connect (Jason; the privacy URL needs the
   public repo); then submit 1.0.
2. After 1.0: `[session]` #117 commit the App Store screenshot test, with a `make` target.

## Holds
- Fork Meerkat or not: the revisit was due 2026-12-16; no outcome is recorded. Jason is watching meerkat-crm#256 (no
  answer to the 2026-12-09 "has development stopped?" post) and prefers not to fork. Upstream
  `main` already holds the photo delete endpoint and the #85 changes but no release has them.
- `[session]` #114 remove a profile photo: Meerkat 1.8.0 has no way to do it, in the API or the
  web app; waits on a release with `DELETE /contacts/:id/profile_picture`.
- `[session]` #85 waits on the next Meerkat release (`photo_thumbnail` as a path, new keys).
- `[session]` #90 (seed-dev diary text for journal notes) waits for the next dev reseed.
- OIDC sign-in waits on meerkat-crm#348. Until then OIDC accounts paste a token.
- Jason's own Meerkat use is on trial; it waits on meerkat-crm#345.

## Unverified
- PR refs #3 to #87 on GitHub still serve the original `design/logo-source.jpg`. Its C2PA data
  says only "Created by Google Generative AI", with no personal data. The 2026-12-12 Support
  ticket did not cover these refs. Jason has not decided whether that matters before #29.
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
- Whether Jason's servers set `TRUSTED_PROXIES` (`docs/meerkat-api-1.8.0.md` §7).
