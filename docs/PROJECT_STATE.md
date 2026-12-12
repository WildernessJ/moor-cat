# Project State — Moor Cat

_Last updated: 2026-12-11_

## Live now
- Nothing is released; the GitHub repo is private. Goals: `docs/GOALS.md`.
- Notes are editable (#77, ADR-0011). Jason checked them on his phone (2026-12-09).
- Reminders are editable (#78, PR #101). The contact page creates, edits and deletes them. A
  swipe, the row menu or a VoiceOver action completes one, on the contact page and the
  Reminders tab. On Meerkat 1.5.0 to 1.7.x, Complete is hidden for a repeating reminder that
  does not count from completion (`ServerFeature.fixedDateCompletion`). Checked with live-check
  writes on the dev server (1.8.0) and a throwaway 1.7.0 container, and with the live UI test.
  Jason checked add, edit, delete, swipe Complete, Edit Reminder and large text on his phone
  in Moor Cat Dev (2026-12-11).
- Activities are editable (#79, PR #102): create, edit and delete from the contact page, with
  participants chosen in a searchable picker. live-check writes passed on the dev server (1.8.0)
  and throwaway 1.7.0 and 1.5.0 containers; no `ServerFeature` gate was needed. Not yet checked
  on the phone.
- Everything else is read-only apart from sign-in and sign-out. Tabs: Contacts, Birthdays,
  Reminders and Journal, plus Settings, an offline snapshot, password or token sign-in, and
  Meerkat 1.5.0 and later (ADR-0002 to ADR-0005, ADR-0007 to ADR-0009).
- Debug builds are a separate app, Moor Cat Dev (`org.holdy.moorcat.dev`, PR #95).
- TestFlight (#18): Jason's iPhone has build `20261210.1343` (commit `7991551`). It lacks #97,
  #98, #78 and #79.
- App Store paperwork is ready: export compliance (ADR-0006), privacy manifest and "Data Not
  Collected" (ADR-0010), and the approved icon (`design/README.md`).
- Dev server (#32, access in `CLAUDE.local.md`): 1,008 made-up contacts from `make seed-dev`.
  A full `make live-check` takes about 45 minutes there; the last full run (2026-12-07) found 0
  mismatches.

## Next up
The App Store release waits until the app edits every resource it shows (ADR-0011, #76).
1. Editing, part 2: `[pstack]` #80 contact fields and new contacts, `[session]` #103 duplicate
   create after Try Again on an edited draft (notes, reminders, activities).
2. Editing, part 3: `[pstack]` #81 relationships, `[pstack]` #82 employment history,
   `[pstack]` #83 profile photo.
3. Badge: **Decide first** `[session]` #61 overdue badge on the Reminders tab.
4. Release: **Decide first** `[session]` #28 listing (needs a privacy policy URL),
   **Decide first** `[session]` #29 public repo and submission.

## Holds
- OIDC sign-in waits on meerkat-crm#348. Until then OIDC accounts paste a token.
- `[session]` #85 waits on the next Meerkat release (`photo_thumbnail` as a path, new keys).
- `[session]` #90 (seed-dev diary text for journal notes) waits for the next dev reseed.
- Jason's own Meerkat use is on trial; it waits on meerkat-crm#345.

## Unverified
- Activities on the phone (#79): add from a contact page, change people, edit and delete, in both
  the separate and timeline layouts.
- `meerkat-dev`'s `ENCRYPTION_KEY` was printed into a session's context by `docker inspect`
  (2026-12-11). Not written anywhere. Rotate or not: Jason's call (made-up data only).
- 1.5.0 to 1.7.x: a repeating reminder already completed in the web UI with "count from
  completion" off is stuck (`completed: true`, date never moves), and the app still lists it as due.
- Meerkat 1.5.0 to 1.6.x were not run for reminder writes; 1.7.0 shares their handlers.
- How 1.8.0 completes a fixed-date reminder that is not yet due: not measured.
- Timeline mode with editing on shows a "Notes" section that holds only "Add Note" (#77).
- At `.accessibility5` the new journal note title shows "New Journal No…" (#89). Long names
  break mid-word with hyphens (#88).
- No live-check has run against Jason's real data, only phone spot checks (2026-12-07).
- App Review can still question ADR-0006 and ADR-0010.
- Live UI test (about 8 to 12 minutes now): its Maps step fails on `main` too (2026-12-11); a
  likely cause is that `scrollTo` only swipes up and can pass the address row after the website
  step; its photo step misses about 1.4% of the time; it has no
  search step (#4).
- `make device`: not reachable over the VPN away from home (2026-12-05).
- Open API facts (`docs/meerkat-api-1.8.0.md` §9): the server timezone, and whether all clients
  share one rate-limit bucket.
