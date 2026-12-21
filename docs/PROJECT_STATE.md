# Project State — Moor Cat

_Last updated: 2026-12-20_

## Live now
- 1.0.0 is with App Review (submitted 2026-12-20): build `20261220.1736`, commit `fa44885`, tag
  `v1.0.0`, GitHub pre-release. Release is manual after approval. Not offered in China mainland or
  France (ADR-0006). Jason checked the build's code (build `20261220.1433`, same code, version
  0.1.0) on the phone against his own 1.8.0 server. App Review signs in to a demo server; its
  details are only in `CLAUDE.local.md`. On 2026-12-20 an automated App Review message asked
  about VPN features. Jason replied that the app has none and resubmitted, and he put the same
  answer in Notes under App Review Information.
- The repo is public (2026-12-19). CI (`.github/workflows/test.yml`, `xcode-27` runner, Xcode
  27.3, XcodeGen 2.49.1) runs project drift, `make test-build` and `make test` on each pull request
  and push to `main`. Ruleset "Main": pull request, squash only, `test` required; the repository
  admin bypasses it, so checkpoint commits go straight to `main` (convention, not enforced).
- Issues (ADR-0018): route labels `pstack` and `session`, milestones `1.0`, `1.1` and `Later`, and
  issue forms that add `needs-triage`. Rules in CLAUDE.md.
- In 1.0, each checked by Jason on the phone: browse contacts, relationships, birthdays,
  reminders (with the overdue badge, #61) and the journal; an offline snapshot (format 13);
  password or token sign-in, and plain HTTP to a local-network or Tailscale server after a warning
  (ADR-0017). Edit notes, reminders (complete and skip), activities, contacts, relationships,
  jobs and profile photos (with crop); delete and archive contacts; birthday reminders follow the
  birthday (#123; Try Again fixed in #136). Thumbnails sent as paths are fetched after each
  refresh, paced under the rate limit (ADR-0015).
- Supported Meerkat: 1.8.0 and later (ADR-0012). Debug builds are a separate app, Moor Cat Dev
  (`org.holdy.moorcat.dev`).
- App Store listing (#28, closed): screenshots are only on Jason's Mac, in `build/AppStoreShots/`
  (6.9-inch) and `build/AppStoreShots-6.3/` (1206 × 2622, the size App Store Connect asked for).
- Dev server (#32, access in `CLAUDE.local.md`): 1,007 made-up contacts. A full
  `make live-check` takes about 45 minutes; the last full run (2026-12-07) found 0 mismatches.

## Next up
Jason, 2026-12-18: ship the public 1.0, whatever upstream does. Do the groups in order.
1. Approval: when App Review answers, record it on `[session]` #29 and close it. On approval, run
   `gh release edit v1.0.0 --prerelease=false`, close `[session]` #120, Jason releases 1.0 in App
   Store Connect, and tear down the demo server (`CLAUDE.local.md`). On rejection, fix and resubmit.
2. 1.1: `[session]` #126 parity groups B and C; `[session]` #138 live UI test and the new Save
   Password prompt; `[session]` #117 commit the App Store screenshot test; `[session]` #134
   Settings last in the Contacts toolbar.
3. iOS integration (Later): `[pstack]` #143 widgets and `[pstack]` #142 App Intents first (they
   share the App Group and Keychain access group question); then `[pstack]` #140 Spotlight and
   `[session]` #141 share a contact card.
4. Accessibility (Later, low priority): `[pstack]` #139, with an appearance setting.

## Holds
- Fork Meerkat: no (ADR-0014). Waits on an answer in meerkat-crm#256. Reopen if upstream has no
  merge or release by 2027-01-31.
- `[session]` #114 remove a profile photo: waits on a Meerkat release with
  `DELETE /contacts/:id/profile_picture`.
- `[session]` #85 new user-settable keys: waits on the next Meerkat release.
- `[session]` #90 seed-dev diary text for journal notes: waits for the next dev reseed.
- OIDC sign-in waits on meerkat-crm#348; until then OIDC accounts paste a token.
- Jason's own Meerkat use is on trial; it waits on meerkat-crm#345.

## Unverified
- App Review can still question ADR-0006 and ADR-0010, or the demo server sign-in, or ask
  about VPN again (see PITFALLS).
- The Reminders badge (#61) changing at local midnight in a running app.
- Live UI test flakes, not filed: the Maps step (`Failed to tap "detail-map"`; likely fix is
  `swipeDown()` before `scrollTo(address, app)`), the Settings Timeline switch once staying off
  (2026-12-13), and the Birthdays step, which expects a "Relationships" heading.
- Large text: #89, #88, a long organization cut off in the job editor (PR #111, not filed);
  Timeline mode with editing on shows a "Notes" section with only "Add Note" (#77).
- The 1.8.0 marker (`hide_empty_contact_fields`, PR #105) was never probed on a live 1.7 server.
- No live-check has run against Jason's real data, only phone spot checks (2026-12-07).
- Whether Jason's servers set `TRUSTED_PROXIES` (`docs/meerkat-api-1.8.0.md` §7): all clients of
  one server may share one rate-limit bucket.
- Contact delete (#122) and archive (#124): no live UI test drives them; the "Deleting…" row, the
  failure alerts and the page closing after a 404 were not tried on the phone.
- Contacts list: with Show Archived on, the subtitle does not say so, and archived contacts'
  thumbnails still download last. Not filed.
- Live-check writes leave 2 reminder completion records on the dev server each run (Meerkat
  1.8.0's `DeleteReminder` keeps them). Not filed.
- Local HTTP (#132): no sign-in over Tailscale was tried; the `100.64.0.0/10` ATS exception was
  measured only on the simulator. `make device` was not reachable over the VPN (2026-12-05).
- Linking a contact deleted elsewhere shows the relationship as gone until the next refresh.
