# CLAUDE.md — Moor Cat

@./docs/coding-workflow.md

## What this is
Moor Cat is a native SwiftUI iPhone client for Jason's self-hosted Meerkat CRM
(`meerkatcrm/meerkat-crm`), talking to its REST API. It looks up people and the relationships between
them (kids, spouses, parents) on the phone. Goals in `docs/GOALS.md`. Repo
WildernessJ/moor-cat (public since 2026-12-19); MIT license (ADR-0001). Meant for public App Store release.

## Meerkat server
- Jason's own server, its token and other personal facts are in `CLAUDE.local.md`, which git
  ignores. Never copy them into tracked files.
- REST API at `/api/v1`. Auth is a per-user token, `Authorization: Bearer meerkat_<token>`,
  made in Meerkat's settings.

## Commands
- **Generate:** the Xcode project comes from `project.yml` (XcodeGen). `project.pbxproj` is
  tracked; run `xcodegen generate` after you change `project.yml` or add or remove a file, and commit the result.
- **Build:** `make build` (generic iOS device, `CODE_SIGNING_ALLOWED=NO`).
- **Test:** `make test` runs the suite on the iPhone 17 simulator (`SIM=` picks another), signed
  ad hoc: an unsigned simulator app gets no Keychain. Tests talk to `StubServer`, and the app
  shows nothing while it hosts them (convention, not enforced: an unstubbed client would go out).
  `make test-build` compiles the tests, the live UI check and live-check without running them. It
  first runs `scripts/check-typetext.sh`, which fails when a UI test types outside
  `replaceText(in:with:)`; that helper refuses secure fields, so tests paste tokens (#5). Then it
  runs `make live-check-build`, which compiles live-check with no credentials or network (#52).
- **CI:** `.github/workflows/test.yml` runs on each pull request, and on each push to `main` that
  changes more than `docs/` and the `.md` files at the root, on the `xcode-27` runner with Xcode 27.3
  and XcodeGen 2.49.1. It fails when `xcodegen generate` changes a committed file, then runs
  `make test-build` and `make test`. It uses no secrets and never runs live-check or the live UI test. Keep its Xcode and XcodeGen versions the same as the Mac's.
  GitHub sometimes gives the job no runner and cancels it after 15 minutes, with no steps and no log.
  `.github/workflows/rerun-no-runner.yml` then runs it again, up to three attempts in all. Look at
  the attempt number before you read a failed run as a code failure. After the third attempt, run
  `gh run rerun <id>` by hand.
  `gh pr checks --watch` right after `gh pr create` prints "no checks reported" and exits 1, because
  GitHub needs some seconds to register the run. That is not a failed check. Find the run with
  `gh run list --workflow test.yml --branch <branch>`, then use `gh run watch <id> --exit-status`.
  Without `--workflow`, you can get the skipped "Rerun without runner" run, on which `gh run watch`
  exits 1.
- **CI got no runner:** after the first attempt with no runner, run `make ci-local PR=<number>`
  (ADR-0027). It runs the CI steps on this Mac on the pull request's head merged with `main`, in a
  fresh clone, and refuses a pull request from a fork. When it passes, a session may merge with the
  command it prints: `gh pr merge <number> --squash --admin --match-head-commit <sha>`. Use `--admin`
  only when no attempt for that commit got a runner and ci-local passed on that commit
  (convention, not enforced: the bypass works without either). `--match-head-commit` makes
  GitHub refuse the merge if the head changed. If CI gets a runner first, wait
  for its result. A test that fails in either place blocks the merge.
- **Phone:** `make device` builds the Debug app and installs it on the one reachable iPhone
  (`DEVICE=` picks another). Debug is its own app, `org.holdy.moorcat.dev`, "Moor Cat Dev", with
  the DEV icon from `scripts/dev-icon.swift`, so it sits beside the TestFlight build with its own
  sign-in (PR #95). Keep `org.holdy.moorcat` on the phone a Release (TestFlight) build. Two
  Debug builds share one executable UUID (the Debug stub). iOS then gives the second app no
  Local Network permission and never asks, and its requests fail as "This iPhone is offline"
  (2026-12-10). A paired iPhone installs over the network; no cable is needed when `xcrun devicectl list devices` shows it as `available (paired)`. If `xcodebuild` reports `PLA Update available`, the account holder
  must accept Apple's new agreement at developer.apple.com/account.
- **TestFlight:** `make testflight` archives the Release app and uploads it to App Store Connect
  (`NO_UPLOAD=1` stops after the archive). It refuses uncommitted changes, so each upload matches
  a commit. The build number is the UTC time, `YYYYMMDD.HHMM`. Signing uses the Apple ID signed in
  to Xcode, and Xcode makes the distribution certificate in Apple's cloud: no signing secret is on
  disk or in the repo. The app record is `org.holdy.moorcat` in App Store Connect. Leave France and
  China mainland out of App Store availability (ADR-0006; China needs an ICP filing).
- **Release:** set `MARKETING_VERSION` in `project.yml` to the App Store version first: App Store
  Connect offers a version only builds with the same version string. When a build goes to App
  Review, tag its commit `v<version>` as an annotated tag that names the build number, push the
  tag, and run `gh release create v<version> --verify-tag --prerelease`. When Apple approves it,
  run `gh release edit v<version> --prerelease=false` (#120). For each version, put the no-VPN
  answer in Notes under App Review Information: the app has no NetworkExtension code and makes
  no VPN; the user's own VPN only lets the phone reach their server. Apple's automated scan asked
  about VPN features for 1.0.0, likely because of the `100.64.0.0/10` ATS exception (ADR-0017)
  and the "VPN" and "Tailscale" text in the app. If App Review asks again, give the same answer.
- **Live checks** (real server; `MEERKAT_URL` and `MEERKAT_TOKEN` in the environment, never as
  arguments): `make live-check` compares derived relationships (with their gender), job order and
  notes with Meerkat's per-contact endpoints, every activity and its participants, also those
  with no participants, with `GET /activities`,
  reminders with `GET /reminders`, circle members with `GET /contacts?circle=`, and journal notes
  with `GET /notes`, and on Meerkat 2.0 each contact's life events with
  `GET /contacts/:id/life-events` (#151, ADR-0025) and gifts with `GET /contacts/:id/gifts` (#153), and the
  upcoming birthdays with the part that `GET /contacts/birthdays` lists (this month and next, cut after two
  weeks and five entries, #192), and fetches
  each photo of a note or an activity (#173), and checks that every contact with a photo has a
  thumbnail, fetching each one a server sends as a path (#118);
  `make live-ui-test` drives the app on the simulator and saves screenshots to
  `build/LiveUI-*.xcresult`. `make widget-ui-test` runs `WidgetUITests`, which adds the two widgets to
  the simulator's Home Screen, taps them and leaves them there (#143). Run it when widget code changes;
  `make live-ui-test` skips it. Each UI test stops after 15 minutes and records screenshots, not video:
  a hung test once ran for four hours and wrote 21 GB. Give each loop in a UI test a limit
  (convention, not enforced), and go back with `backToRoot`, which has one. A new simulator lists the app in the widget gallery only
  after a few minutes. With `MEERKAT_USERNAME` and `MEERKAT_PASSWORD` also set, live-check
  creates a token by password sign-in, uses it, revokes it and expects 401, and the live UI test
  signs in with the password and signs out. On Meerkat 2.0, live-check then starts a browser sign-in
  (#145), approves it with a password session as Meerkat's web page does, gets the token through the
  app's client, uses it, revokes it and expects 401, and checks that a denied one gives no token. On
  1.8.0 it checks that the app reports browser sign-in as unsupported. On 2.0, `testBrowserSignIn`
  opens the browser from the app and approves the sign-in with a password session while the browser is
  up. Never run either with a wrong password: Meerkat locks
  the account from the 5th failed sign-in. With the password and `MEERKAT_ALLOW_WRITES=1`,
  live-check also changes that account's password to a temporary one through the app's client,
  checks that the first token still works, signs in with the temporary password, changes it back,
  signs in with the old one and revokes its test tokens (#162). It changes the password back after a
  failed step too. The live UI test changes the password in Settings and changes it back. The
  temporary password is `MEERKAT_PASSWORD` followed by ` moorcat-live-check` or ` moorcat-ui-test`
  (each starts with a space). If a run stops before it changes the password back, sign in with that
  one. With `MEERKAT_ALLOW_WRITES=1`, live-check then
  creates, edits and deletes a test note on a contact and one in the journal, then creates, edits,
  completes, skips and deletes test reminders on a contact (a skip must add no record to
  `GET /contacts/:id/reminder-completions`; a completion must add one) and deletes the completion
  records that they logged (the contact's other records must stay, #158), then creates a test
  activity with two of the first three unarchived contacts, edits it (title only, then each
  change of participants, a cleared location and no participants, when the app's activities
  download must still hold it) and deletes it, then creates one with no participants, runs the
  failed-POST check on it and deletes it (#157), then creates an unlinked test relationship on the first
  unarchived contact, runs the failed-POST check on it, edits it, links it to the second contact,
  unlinks it and deletes it, then on a test contact of its own creates two current jobs, runs the
  failed-POST check, edits the later job, ends it and deletes both, checking after each step that
  the contact's organization, department, job title and role are what the app's patch predicts,
  all through the app's write layer, and deletes that contact with the cleanup delete (see below).
  On Meerkat 2.0 it also adds a photo to each test note and to the first test activity, replaces it, checks that
  a text edit keeps it, and removes it twice (#173, ADR-0026).
  On Meerkat 2.0, on a test contact of its own it then creates a life event with a note that is hard
  to read from a CSV, runs the failed-POST check, takes the year off its date and deletes it. After
  each step it checks that a GET of the contact's list is what the app's patch predicts, and before the
  delete that a fresh snapshot holds the same event (#151). It deletes that contact with the cleanup delete. On two more test
  contacts it creates a gift for both with notes that are hard to read from a CSV, runs the failed-POST
  check, changes only the title (both contacts must stay), marks the gift as given, takes one contact off
  it and deletes it. After each step it checks that a GET of each contact's list is what the app's patch
  predicts, and before the delete that a fresh snapshot holds the same gift (#153). It deletes both
  contacts with the cleanup delete. On two more test contacts it sends each kind of bulk edit twice: a circle
  added and removed, a text that one contact keeps and then one that replaces it, a city with an organization,
  archive and unarchive. It checks both contacts with raw GETs each time (the second time must report 0
  updated), and deletes both with the cleanup delete, also after a failed step (#195). Then on another
  test contact with a birthday it switches the birthday reminder on, puts the reminder a year
  later, changes only the birthday's year, changes the birthday and clears it through the app's
  `BirthdayReminderWriter`, checks with a GET of the contact's reminders that the reminder is made
  as Meerkat's web app makes it, comes back to the next occurrence, moves to the new birthday's
  next occurrence and then goes (#123), and deletes that contact with the cleanup delete. Last it creates a test
  contact, runs the failed-POST check on it and edits it (last name, emptied emails, a custom
  field, circles) through the write layer, uploads a photo to it twice (a new `photo` name each
  time, a 400×400 photo and a 48×48 thumbnail served). On Meerkat 2.0 it then removes the photo twice and
  checks that none is served (#114). Then it puts a test reminder on it, archives
  it and unarchives it through the write layer, and checks after each step that a GET of the contact
  is what the app's archive patch predicts and that the contact's reminders are gone (#124).
  Then it links a test relationship of the first unarchived contact to it and makes a test
  activity with both, deletes the test contact through the write layer, and checks that the
  contact answers 404, the relationship stays unlinked and the activity stays without it, as the
  app's delete patch predicts. On Meerkat 2.0 it then finds the contact in the trash, restores it through
  the app's client, and checks with GETs that its fields and a test life event are as before the delete, that the
  relationship stays unlinked and that the activity has the contact again. It deletes the contact again
  through the write layer, deletes it for good, and checks that the trash does not list it and that the
  contact answers 404 (#152). Then it deletes the relationship and the activity. Last it changes
  each of the account's field settings through the app's client, checks each with a GET, and
  puts the exact old values back, also after a failed step (#161). On Meerkat 2.0 it also writes the
  2.0 fields: a contact's note, pronouns and typed gender, a relationship's dates, an activity's end
  date, the hidden Employment History and Gifts, the "Me" contact (#85), and each mode of the birthday filter. After
  each change of the mark or the filter it compares the upcoming birthdays with the server's (#192). On 1.8.0 it says that it skips them. After a failed step it deletes what it made, the contact with
  the cleanup delete: a plain `DELETE /contacts/:id`, and on Meerkat 2.0 also a
  `DELETE /trash/contacts/:id` for that one id, so that no test contact stays in the trash.
  `MEERKAT_WRITES_ONLY=1` stops after that. Never call `DELETE /trash/contacts` (Empty Trash) in
  live-check or in the live UI test: the trash can hold real contacts (convention, not enforced). The same
  flag makes the live UI test add a reminder, complete it with a swipe and delete its record on the
  contact page (#158), add a note on a contact, find it with the Contacts search and delete it from its page (#194), on Meerkat 2.0 make two contacts, select both, add a new circle to them and delete them for good (#195), add an activity on a contact
  and delete it, add a circle's people in a new activity and cancel it (#189), add one with no people on the Activities tab and delete it (#157), and add a
  relationship whose contact it makes in the picker, then delete both (#159), and flip Hide Empty
  Fields and back, then add, rename and remove a custom field (#161). On Meerkat 2.0 it also fills the 2.0 fields on a
  test contact, adds a profile photo and removes it (#114), adds a reminder, marks the contact as deceased and deletes the reminder in the question that follows (#188), adds a gift, edits it, marks it as given and deletes it (#153), adds an anniversary as a life event, edits it and deletes it (#151), adds a note with a photo from the simulator's library, replaces and removes the photo and deletes the note (#173), marks the contact as "Me", hides Employment History and puts all of it back (#85). Then it deletes
  the contact, restores it from the trash, deletes it again and deletes it for good (#152). It skips all of this
  when the account already has a "Me" contact. In `testBirthdayFilter` it sets the birthday filter to one circle, sees the
  Birthdays tab say so and puts All Contacts back, then puts the account's old filter back through the API (#192). Writes are off by default because live-check is sometimes pointed at a server with
  real data.
  A full live-check on the 1.8.0 dev server takes about 45 minutes: four paced requests for each of about
  1,000 contacts. For a change that affects only Meerkat 2.0, run it there with `MEERKAT_ALLOW_WRITES=1` and
  `MEERKAT_WRITES_ONLY=1`, which also does a full refresh. A server that holds no records of a kind proves
  nothing about that kind: add some made-up ones to a test server before the comparison (#151).
- **Widgets** (#143, ADR-0022): the extension target `MoorCatWidgets` compiles `MoorCatWidgets/`,
  `MoorCat/Widgets/` and three files of `MoorCat/Domain/`. Never add `MeerkatClient.swift` or
  `CredentialStore.swift` to it (convention, not enforced). The app and the extension share the App
  Group in the build setting `MOORCAT_APP_GROUP`: `group.org.holdy.moorcat`, or
  `group.org.holdy.moorcat.dev` in Debug. Never rename a widget's `kind`: iOS then drops the widgets
  that users placed. iOS sends a widget's URL to the app with no registered scheme, so
  `simctl openurl` can't open one.
- **App Store screenshots:** `make screenshots` (`MEERKAT_URL` and `MEERKAT_TOKEN` of the seeded dev
  server) runs `ScreenshotTests` twice (light, then dark) on a new iPhone 17 Pro Max simulator, deletes the simulator, and
  replaces `build/AppStoreShots/` with shots 01 to 09 (1320×2868) when all nine exist (#117). Look
  at each shot before you upload it: the scroll positions depend on the seeded contact Inés Park,
  and the Birthdays and Reminders shots change with the date. The seeded reminders become overdue with
  time: move most of them to later dates on the dev server first, or the shot is all red. `dark_shots` in
  `scripts/screenshots.sh` names the shots in dark mode. The scheme is `MoorCatScreenshots`;
  `make live-ui-test` skips this test. It fails while the account shows empty fields, because they
  move the scroll positions: turn on Hide Empty Fields for the dev account first (#161). For the 6.3-inch slot, scale copies to 1206×2622 with
  `sips -z 2622 1206`.
- **Test data:** `make seed-dev` fills an empty Meerkat account with made-up contacts, links,
  notes, activities, reminders, jobs, pictures and, on Meerkat 2.0, gifts (`SEED_CONTACTS`, default 1000). It refuses an
  account that holds data. The same seed gives the same data. At Meerkat's rate limit, 1,000
  contacts take about an hour; while it runs, other requests to that server get 429. To reseed,
  recreate the account or the server's database.
- **Worktrees:** `git worktree add .worktrees/<slug> -b feat/<slug>` (or `fix/`).
  Run `make hooks` once per clone. Its `post-checkout` hook links `docs/coding-workflow.md`
  (gitignored) into each new worktree, so a session there gets the coding workflow. Convention,
  not enforced: a clone without `make hooks`, or `git worktree add --no-checkout`, gets no link.
- **Merge:** run `gh pr merge` as its own command. The repo allows `Bash(gh pr merge:*)`, but a
  command that adds other steps (`--delete-branch`, `git worktree remove`, `git pull`) goes to the
  auto-mode classifier, which can refuse it.
- **Clean up after the merge (Jason, 2026-12-30):** before the session ends, remove the worktree and
  delete the local branch, in separate commands. GitHub deletes the remote branch. First check that the
  worktree has no uncommitted work and that the branch tip is the pull request's `headRefOid`. Then use
  `git branch -D`: after a squash merge, `-d` refuses. Keep a branch with unmerged work, and name it in
  the report. Convention, not enforced.

## Codebase rules
- Never hand-edit or hand-merge `project.pbxproj`.
- Target and product name stay `MoorCat`, with no space: a space breaks the test host path.
  The display name comes from `INFOPLIST_KEY_CFBundleDisplayName`: `Moor Cat` in Release,
  `Moor Cat Dev` in Debug.
- Swift 6 language mode with complete strict concurrency; warnings fail the build.
- The Meerkat server URL and API credentials live only in the iOS Keychain, never in code,
  defaults or logs.
- No code copied from LeoKlaus's third-party Meerkat iOS client or its API wrapper: both were
  published without a license (meerkat-crm#107, April 2026).
- Read-only is the first phase, not the design: the app will edit (Jason, 2026-12-05). For each
  resource the app shows, keep every field a user can set in Meerkat, in the model and the
  snapshot, even when only editing would use it. Leave out only server bookkeeping (such as a
  reminder's `email_sent` and `last_sent`). A write starts from a fresh GET, never from the
  snapshot (ADR-0004). Convention, not enforced: no check compares the models with Meerkat's.
- API reference: `docs/meerkat-api-1.8.0.md`, and `docs/meerkat-api-2.0.1.md` for what changed after
  it. Both were read from Meerkat's source. `MeerkatRelease` says which one the server is, from the
  `hidden_contact_tabs` key of `/users/me` (ADR-0023). Test a 2.0 change on both releases.
  The app supports Meerkat 1.8.0 and later (ADR-0012). It refuses an older server when the
  `/users/me` reply has no `hide_empty_contact_fields` key.
- At 1.8.0, Meerkat's `docs/openapi.json` documents only notes; from 2.0.0 it describes the whole
  REST API. For what it leaves out, read Meerkat's source
  (MIT), mainly `backend/routes/routes.go` and its handlers. Code copied from Meerkat keeps its
  MIT notice. A fresh clone is on `main`, which can have routes that no release has. Run `git checkout v<ver>` before you read
  the source, and check the oldest supported tag as well.
- Layouts that change at large text sizes: use `dynamicTypeSize.isAccessibilitySize` with
  `AnyLayout`, not `ViewThatFits`. Text that can wrap always "fits", so `ViewThatFits` picks the
  first choice and breaks words; `fixedSize` on that choice hid the text on the phone (PR #55).
  To check a layout before it goes to the phone, render the view with `ImageRenderer` in a
  scratch unit test at both sizes. `ImageRenderer` cannot draw a `Form` or `List`: it draws a
  yellow "unsupported view" placeholder. For those, host the view in a `UIWindow` with
  `UIHostingController` and use `drawHierarchy` (#42). Make the window with
  `UIWindow(windowScene:)` and the test host's scene: `UIWindow(frame:)` is deprecated in iOS 26
  and fails the build. Keep the window at phone height: a 4000-point window drew blank.
  Convention, not enforced.
- SwiftUI hyphenates long words at large text sizes, so a host name or other identifier can show
  hyphens that are not in it. Show identifiers with `HostNameText` (`SettingsView.swift`) or its
  `.typesettingLanguage(Locale.Language(identifier: "zxx"))`, which turns hyphenation off (#84).
  Convention, not enforced.
- Alerts: SwiftUI sets an alert's `isPresented` binding to false before a button's action
  runs. A Try Again action takes the failed value from the alert's `presenting:` value, as
  `ContactArchiver.set(_:)` does, never from state the binding clears (#124, #136).
  Convention, not enforced.
- Confirmation dialogs: attach a list row's `confirmationDialog` to the row, not to the `List`, as
  `ReminderCompletionRow` does. On iOS 26 and later the dialog draws an arrow at the view that it
  is attached to; on the `List`, the arrow pointed at a different row (#158). Convention, not
  enforced.
- Pushed views with a search field: bind `searchable(isPresented:)` and set it to false before the
  view calls `dismiss()`, as `ParticipantPicker` does. If the search is still open, the search bar
  and the keyboard stay on the screen below and hide its toolbar (#85). Convention, not enforced.
- Lists with selection: pass `List(selection:)` a binding only while the user selects, and `nil`
  otherwise, as `ContactListView` does. With a binding, a tap on a `NavigationLink` row selects it
  and opens nothing (#195). Convention, not enforced.
- Editors: when a menu closes while a text field has the keyboard, a long `Form` scrolls back to that
  field. Put `.scrollDismissesKeyboard(.immediately)` on the `Form` of an editor that has both, as
  `JobEditorSheet` does (#176). Convention, not enforced.
- Menus: a `Menu` in a `Form` row opens only from its label. Give the label
  `.frame(maxWidth: .infinity, alignment: .leading)` and `.contentShape(Rectangle())`, as Add Circle in
  `ParticipantRows` does, or a tap on the rest of the row does nothing (#189). Convention, not enforced.
- UI tests: on the Journal tab, `app.searchFields` is empty until `swipeDown()` on the list opens
  the iOS search drawer. The Contacts tab shows its search field at launch.
- UI tests: about 5 s after a password sign-in, iOS shows "Save Password?". `app.sheets` does not
  see it, and it takes the next tap. Its "Not Now" button is in the app's hierarchy on iOS 27.2
  (the test also looks in SpringBoard). The button exists while the prompt still fades in, and iOS
  can drop a tap made then. Tap until the button is gone, as `dismissSavePasswordPrompt` does
  (#24, #138).
- UI tests: never type or paste a password into a web page that the app opens. A UI test can't read a
  web field back or see its Paste menu, and Command-V can also type a "v". That sent a wrong password
  (#145). `testBrowserSignIn` approves through the API instead. Convention, not enforced.
- UI tests: a List draws only the rows near the screen, so `.exists` on a header or row changes
  when the page grows (#78). Assert the relation you mean, such as a row above a header, not
  bare existence. Convention, not enforced.
- UI tests: SwiftUI copies the identifier of `PeriodDateRows` and `PartialDateRows` to the title text
  and to each menu. To open a menu, use `app.buttons.matching(identifier:).firstMatch`, as
  `testEditorMenusKeepTheirPlace` does. With `descendants(matching: .any)`, the first match is the
  title, and a tap on it does nothing (#176). Convention, not enforced.
- Don't call the app "official", and don't use the Meerkat name or logo as its branding
  (meerkat-crm#107: allowed only for open-source clients).

## Records
- Open work: GitHub Issues. ADRs: `docs/DECISIONS/`. Sitrep: `docs/PROJECT_STATE.md`.
  Traps: `docs/PITFALLS.md`. `/checkpoint` keeps all three current.
- Issues: the route is a label, `pstack` or `session`, not a title prefix. Only people with
  triage access can set labels; an issue form's `labels:` sets them for anyone, so the forms in
  `.github/ISSUE_TEMPLATE/` must never list a route label (convention, not enforced). Outside
  issues arrive with `needs-triage`: give each a route label and a milestone (`1.0`, `1.1` or
  `Later`), then remove `needs-triage`. Next up in `docs/PROJECT_STATE.md` repeats each route,
  and the two must match. Timing goes in the milestone, not the title.

## Deviations
None yet.
