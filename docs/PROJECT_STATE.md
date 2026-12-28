# Project State — Moor Cat

_Last updated: 2026-12-28_

## Live now
- 1.0.0 is Waiting for Review (submitted 2026-12-20, checked 2026-12-27): build
  `20261220.1736`, commit `fa44885`, tag `v1.0.0`, GitHub pre-release. Release is manual after
  approval. Not offered in China mainland or France (ADR-0006). App Review signs in to a demo
  server; its details are only in `CLAUDE.local.md`. The no-VPN answer is in App Review Notes
  (CLAUDE.md, Release).
- Meerkat 2.0.0 and 2.0.1 came out 2026-12-27. Build 1.0.0, the one in review, cannot refresh
  against them: 2.0 has no contact `anniversary` key (#150). `main` has the fix.
- The fix for 1.0.0 is on the local branch `fix/1.0.0-meerkat-2` (worktree
  `.worktrees/anniversary-1.0`), not pushed or uploaded: `v1.0.0` plus #150, and the test-only
  fixes for #138 and #148. Checked 2026-12-27: 563 unit tests; on 2.0.1, live-check with writes
  (0 mismatches) and the four live UI tests; on 1.8.0, the family UI test.
- The repo is public (2026-12-19). CI (`.github/workflows/test.yml`, `xcode-27` runner, Xcode
  27.3, XcodeGen 2.49.1) runs project drift, `make test-build` and `make test` on each pull request
  and push to `main`. Ruleset "Main": pull request, squash only, `test` required; the repository
  admin bypasses it, so checkpoint commits go straight to `main` (convention, not enforced).
- Issues (ADR-0018): route labels `pstack` and `session`, milestones `1.0`, `1.1` and `Later`.
- In 1.0, each checked by Jason on the phone: browse, edit and the offline snapshot (format 13);
  password or token sign-in; plain HTTP to a local-network or Tailscale server (ADR-0017).
- On `main` for 1.1, in no TestFlight build yet: the Activities tab, and activities with
  no people (#157); completed reminders on the contact page, not offline (#158, ADR-0020); New
  Contact in the relationship editor's contact picker (#159); contact list
  sort orders (#160); field settings, and a contact page that follows Hide Empty Fields (#161,
  ADR-0021, snapshot format 14); Change Password in Settings (#162); Birthdays and Reminders widgets
  for the Home Screen and the Lock Screen (#143, ADR-0022), checked by Jason on
  the phone 2026-12-27, Lock Screen, restart and VoiceOver included.
- Supported Meerkat: 1.8.0 and later (ADR-0012). The latest release is 2.0.1.
- Meerkat 2.0.1 test server: a throwaway container with 68 made-up contacts (`CLAUDE.local.md`).
- Upstream `main` test server (ADR-0019; access in `CLAUDE.local.md`): runs `main` at `8f12585`,
  rebuilt by hand 2026-12-23. The app works with it since #150; build 1.0.0 cannot refresh against
  it. Read-only live-check 2026-12-23: 1,009 contacts, 0 mismatches.
- Dev server (#32, 1.8.0): 1,008 contacts. Last full live-check, with writes, 2026-12-24:
  0 mismatches. Its writes alone passed 2026-12-27, password change and back
  included. The live UI test with writes passed the same day, before #162. After #143 its family test
  and the widget tests passed, without writes.

## Next up
Jason, 2026-12-18: ship the public 1.0, whatever upstream does. Do the groups in order.
1. **Decide first** 1.0 and Meerkat 2.0: does the fixed 1.0.0 build (branch `fix/1.0.0-meerkat-2`)
   replace the one in review? To replace it: push the branch, `make testflight` from it, a phone
   check, then Jason swaps the build in App Store Connect, and the `v1.0.0` tag and pre-release
   move to the new commit. If Apple approves the present build first, it still fails on Meerkat 2.0.
   Then `[session]` #29 record App Review's answer, and `[session]` #120 on approval
   (`gh release edit v1.0.0 --prerelease=false`, Jason releases, tear down the demo server).
2. Meerkat 2.0 support: `[session]` #85 first (API reference at the tag, new fields, and two calls
   for Jason: how the app detects 2.0, and the oldest supported version); then `[pstack]` #152 trash
   and delete wording; `[pstack]` #151 life events.
3. More from Meerkat 2.0: `[pstack]` #145 device sign-in, `[session]` #114 remove a profile photo,
   `[pstack]` #153 gifts, `[pstack]` #154 smaller parity items.
4. iOS integration (Later): `[pstack]` #142 App Intents first (they can run in the app's own process,
   so they may not need the widgets' App Group, ADR-0022); then `[pstack]` #140 Spotlight and
   `[session]` #141 share a contact card.
5. Accessibility (Later, low priority): `[pstack]` #139, with an appearance setting.
6. Parity group C (later or never): `[session]` #126, the audit list. Split an item out when it is next.

## Holds
- The 1.1 release: every issue in the milestone is closed, but no issue covers the release itself
  (new screenshots, version number, TestFlight build). Jason decides when; 1.0 is still in review.
- Ask upstream to add life events and gifts to `includes=` on `GET /contacts` (#151): not asked yet.
  2.0.1 does not have them, so the snapshot would need one more request for each contact.
- `[session]` #90 seed-dev diary text for journal notes: waits for the next dev reseed.
- Jason's own Meerkat use (off Baikal): it waited on a release with upstream #365 and #366. 2.0 has
  both; Jason decides when.

## Unverified
- On Meerkat 2.0, `main` itself has not run: live-check and the live UI test ran only from the 1.0.0
  fix branch. An edit of an activity that has an `end_date` should keep it (read in the code, not
  tried). Until #151 the app shows no anniversaries there.
- Widgets (#143): no signed Release build yet. The first `make testflight` must register the App Group
  `group.org.holdy.moorcat` and the id `org.holdy.moorcat.widgets`. A tap on a contact that the app no
  longer holds was read in the code, not tried.
- App Review can still question ADR-0006 and ADR-0010, or the demo server sign-in, or ask
  about VPN again (CLAUDE.md, Release).
- Change Password (#162), neither filed: the sheet's title is cut off at the largest text sizes, and
  after a 429 the sheet says "pull down to refresh", which it can't do.
- On the phone, not checked by Jason: the VoiceOver Delete action on a completed reminder (#158).
  He checked the rest of #158, saw the Activities tab (#157), and checked
  #159 and #160, large text included, 2026-12-24, and #161 and #162, large text and VoiceOver included,
  2026-12-27.
- The README and App Store screenshots show four tabs; the app now has five. Retake them for 1.1,
  with Hide Empty Fields on for the dev account (CLAUDE.md, App Store screenshots).
- The weekly rebuild of the `main` test server: both paths were run by hand; no scheduled run
  has happened yet. Nobody acts on its notification unless a session runs live-check.
- Live-check with writes (`MEERKAT_ALLOW_WRITES=1`) and the live UI test were not run against
  upstream `main`; the trash for deleted contacts (upstream #373) changes what a delete does.
- New contact on a server without `anniversary` that no refresh has seen yet: a typed date is lost
  with no warning, and Try Again after a lost reply can make a second contact (comment on #150).
- The Reminders badge (#61) changing at local midnight in a running app.
- Live UI test flake, not filed: the Birthdays step's "Relationships" heading.
- Large text: a long organization cut off in the job editor (PR #111, not filed).
- No live-check has run against Jason's real data, only phone spot checks (2026-12-07).
- Whether Jason's servers set `TRUSTED_PROXIES`: all clients may share one rate-limit bucket.
- Contact archive (#124): no live UI test drives it.
- Contacts list with Show Archived on: no subtitle; archived thumbnails still download last.
- Older live-check runs left 35 reminder completion records on the first dev contact. New runs
  delete theirs (#158).
- Reminder row spinner (`reminderActions`) can cover the row's text: read in the code, not seen, not filed.
- Local HTTP (#132): no sign-in over Tailscale was tried.
- Linking a contact deleted elsewhere shows the relationship as gone until the next refresh.
