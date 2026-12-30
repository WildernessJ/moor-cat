# Project State — Moor Cat

_Last updated: 2026-12-30_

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
  and each push to `main` that changes more than docs. GitHub often gives it no runner; then
  `make ci-local PR=<number>` runs the same steps on the Mac (PR #185, ADR-0027). Ruleset "Main": pull request, squash only, `test` required; the repository
  admin bypasses it, so checkpoint commits go straight to `main` (convention, not enforced).
- Issues (ADR-0018): route labels `pstack` and `session`, milestones `1.0`, `1.1`, `1.2` and `Later`.
- In 1.0, each checked by Jason on the phone: browse, edit and the offline snapshot (format 13);
  password or token sign-in; plain HTTP to a local-network or Tailscale server (ADR-0017).
- 1.1.0 is a GitHub release only (tag `v1.1.0`, 2026-12-28, ADR-0024): the Activities tab, and activities with
  no people (#157); completed reminders on the contact page, not offline (#158, ADR-0020); New
  Contact in the relationship editor's contact picker (#159); contact list
  sort orders (#160); field settings, and a contact page that follows Hide Empty Fields (#161,
  ADR-0021, snapshot format 14); Change Password in Settings (#162); Birthdays and Reminders widgets
  for the Home Screen and the Lock Screen (#143, ADR-0022), checked by Jason on
  the phone 2026-12-27, Lock Screen, restart and VoiceOver included.
- TestFlight: 1.2.0 build `20261229.0243`, commit `6b24a03`, uploaded 2026-12-28 so that Jason's phone
  works with Meerkat 2.0. Checked by Jason on the phone the same day:
  it refreshes against his 2.0.1 server, and the widgets show data. It is an unfinished 1.2 and is not submitted to App Review: no tag yet. It holds all
  of 1.1.0 and, of the 1.2 work below, only the 2.0 flag and #85.
- On `main` for 1.2: the Meerkat 2.0 flag (`MeerkatRelease`, ADR-0023) and the
  new 2.0 fields (#85, PR #174): contact note, pronouns and typed gender, relationship dates, activity
  end date, hidden Employment History, the "Me" contact. Snapshot format 15. Checked by Jason on the phone
  2026-12-28, large text, VoiceOver and a 1.8.0 server included.
  Not in the TestFlight build: the trash (#152, PR #178), with delete wording for each release and a Trash
  screen in Settings that restores a contact, deletes it for good or empties the trash; life events
  (#151, PR #179, ADR-0025) and gifts (#153, PR #181), each shown, added, edited and deleted on the contact
  page, offline reading included; photos of notes and activities (#173, PR #182, ADR-0026), shown on the
  contact page, the Journal tab and the Activities tab, and added, replaced and removed in the editors;
  Remove Photo for a profile photo (#114, PR #184); the relationship, job and gift editors stay in
  place when a menu closes (#176, PR #183); and browser sign-in, for single sign-on accounts too (#145,
  PR #186). New token names start with "Moor Cat on iPhone".
  Snapshot format 18.
- Supported Meerkat: 1.8.0 and later (ADR-0012). The latest release is 2.0.1. API references:
  `docs/meerkat-api-1.8.0.md` and `docs/meerkat-api-2.0.1.md`.
- Meerkat 2.0.1 test server: a throwaway container with 68 made-up contacts, 7 gifts, 6 life events and 3
  photos on notes and activities (`CLAUDE.local.md`). 2026-12-29, with #173: live-check with writes and a
  read-only one, 0 mismatches; the live UI suite with writes passed, but for the birthday step of #175 and
  the password test (no password set). 2026-12-30, with #114: live-check, write checks only, and
  `testMeerkat2Fields` passed; `testEditorMenusKeepTheirPlace` (#176) passed there and on the dev server.
  The same day, with #145: a read-only live-check, 0 mismatches, and `testBrowserSignIn` passed.
- Upstream `main` test server (ADR-0019; access in `CLAUDE.local.md`): runs `main` at `8f12585`,
  rebuilt by hand 2026-12-23. The app works with it since #150; build 1.0.0 cannot refresh against
  it. Read-only live-check 2026-12-23: 1,009 contacts, 0 mismatches.
- Jason's own server: upgraded from 1.8.0 to 2.0.1 on 2026-12-28. Read-only live-check after it: 118
  contacts, 0 mismatches. The rollback steps are in `CLAUDE.local.md`.
- Dev server (#32, 1.8.0): 1,010 contacts. 2026-12-29, with #152: live-check with writes, 0 mismatches.
  With #151, #153, #173 and #114 only the write checks were run (`MEERKAT_WRITES_ONLY=1`): all passed.
  2026-12-28, with #85: `LiveUITests` with writes passed. The widget tests last passed there after #143.

## Next up
Jason, 2026-12-28: build 1.2 (Meerkat 2.0). If 1.0.0 still waits for App Review when 1.2 is ready,
1.2 replaces it (ADR-0024). Do the groups in order.
1. Rest of 1.2: `[pstack]` #154 smaller parity items. Then the 1.2 release: screenshots, signed build, App Review.
2. iOS integration (Later): `[pstack]` #142 App Intents first (they can run in the app's own process,
   so they may not need the widgets' App Group, ADR-0022); then `[pstack]` #140 Spotlight and
   `[session]` #141 share a contact card.
3. Accessibility (Later, low priority): `[pstack]` #139, with an appearance setting.
4. Test upkeep (Later): `[session]` #175, two live UI test steps that depend on the server's data.
5. Parity group C (later or never): `[session]` #126, the audit list. Split an item out when it is next.

## Holds
- `[session]` #29 and `[session]` #120 wait for App Review's answer on 1.0.0, or for 1.2. If Apple
  approves 1.0.0 first, Jason decides whether to release it: that build fails on Meerkat 2.0. Then
  tear down the demo server (`CLAUDE.local.md`).
- Ask upstream to add life events and gifts to `includes=` on `GET /contacts`: not asked yet. It would
  replace the second download of each refresh (ADR-0025).
- `[session]` #90 seed-dev diary text for journal notes: waits for the next dev reseed.
- Jason's own Meerkat use (off Baikal): it waited on a release with upstream #365 and #366. His server now
  has both (2.0.1); Jason decides when.
- The stopped 1.8.0 container and its data stay as the rollback copy until Jason trusts 2.0.1.

## Unverified
- Browser sign-in (#145), not checked by Jason on the phone: sign in with the browser on 2.0.1, approve on
  another device while the app is in the background, large text and VoiceOver reading the code. It needs a
  new build. No real single sign-on account and no complete sign-in over `http://` was tried.
- Meerkat's web app can show the dashboard and not the approval page after its login form (3 of 5 tries,
  2.0.1). The sheet tells the user to open the page again. Not reported upstream.
- If the connection drops on the poll that delivers the token (#145), the token stays on the server and the
  app says that the request expired (not filed).
- Trash (#152), not checked by Jason on the phone: the delete wording, Restore, Delete for Good and Empty
  Trash, large text and VoiceOver. Its failure alerts were never seen on screen.
- Life events (#151), not checked by Jason on the phone: his real anniversaries on the contact page and
  offline, add, edit and delete, both page layouts, large text and VoiceOver. It needs a new build: the
  TestFlight build still shows no anniversaries on Meerkat 2.0.
- Gifts (#153), not checked by Jason on the phone: add, edit, Mark as Given, a gift shared by several people,
  the link, offline, the Gifts switch in Settings, large text and VoiceOver. It needs a new build. The shared
  rows of chosen people also changed the activity editor: swipe to remove a person was not tried in either.
- Photos of notes and activities (#173), not checked by Jason on the phone: add from the photo library (a HEIC
  photo from the camera too), replace, remove, the full-screen view with pinch zoom, a photo offline, both
  contact page layouts, large text and VoiceOver. It needs a new build. After the photo picker closes, the
  keyboard can come back over the preview (not filed).
- Remove Photo (#114), not checked by Jason on the phone: tap a contact's photo, then Choose Photo and
  Remove Photo, large text and VoiceOver. It needs a new build. Its failure alert was never seen on screen.
- The editors' scroll fix (#176), not checked by Jason on the phone: any scroll now closes the keyboard in
  the relationship, job and gift editors. It needs a new build.
- UI tests after #180: `make live-ui-test` ran with the new limits (#173). Of the widget tests, only the
  sign-out one did; `make screenshots` was only compiled. In a UI test the app still writes
  about 1 MB of console log each second into the result bundle (not filed).
- On Meerkat 2.0, the timeline step of `testSignInAndOpenFamily` can take a dated life event for a note, so
  it proves less there (not filed).
- On 2.0 the Birthdays tab and the widget still list the "Me" contact (comment on #154).
- Widgets (#143): a tap on a contact that the app no
  longer holds was read in the code, not tried.
- App Review can still question ADR-0006 and ADR-0010, or the demo server sign-in, or ask
  about VPN again (CLAUDE.md, Release).
- Change Password (#162), neither filed: the sheet's title is cut off at the largest text sizes, and
  after a 429 the sheet says "pull down to refresh", which it can't do.
- On the phone, not checked by Jason: the VoiceOver Delete action on a completed reminder (#158).
  He checked the rest of #158, saw the Activities tab (#157), and checked
  #159 and #160, large text included, 2026-12-24, and #161 and #162, large text and VoiceOver included,
  2026-12-27.
- The README and App Store screenshots show four tabs; the app now has five. Retake them for 1.2,
  with Hide Empty Fields on for the dev account (CLAUDE.md, App Store screenshots).
- The weekly rebuild of the `main` test server: both paths were run by hand; no scheduled run
  has happened yet. Nobody acts on its notification unless a session runs live-check.
- Live-check with writes (`MEERKAT_ALLOW_WRITES=1`) and the live UI test were not run against
  upstream `main`; the trash for deleted contacts (upstream #373) changes what a delete does.
- New contact on a server upgraded to 2.0 since the last refresh: a typed anniversary is lost with no
  warning, and Try Again after a lost reply can make a second contact (comment on #150).
- The Reminders badge (#61) changing at local midnight in a running app.
- Large text: a long organization cut off in the job editor (PR #111, not filed).
- Contacts that Jason deleted before the 2.0 upgrade are in Meerkat's trash. Meerkat deletes them for good about
  2027-01-27; he restores any that he wants first.
- Jason's own server does not set `TRUSTED_PROXIES`: all clients behind the proxy share one rate-limit
  bucket. The 2.0 release notes say to set it.
- Contact archive (#124): no live UI test drives it.
- Contacts list with Show Archived on: no subtitle; archived thumbnails still download last.
- Older live-check runs left 35 reminder completion records on the first dev contact. New runs
  delete theirs (#158).
- Reminder row spinner (`reminderActions`) can cover the row's text: read in the code, not seen, not filed.
- Local HTTP (#132): no sign-in over Tailscale was tried.
- Linking a contact deleted elsewhere shows the relationship as gone until the next refresh.
