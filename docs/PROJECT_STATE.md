# Project State — Moor Cat

_Last updated: 2026-12-06_

## Live now
- Nothing is released; the GitHub repo is still private. Goals: `docs/GOALS.md` (public,
  open-source under MIT per ADR-0001, read-only first, offline cache).
- The app signs in with a server URL and API token (Keychain only), searches contacts and shows
  outgoing and incoming relationships (ADR-0002). It saves the last download as an encrypted file
  and shows it offline (ADR-0003). The contact page shows every contact field the account enables
  (ADR-0004), Employment History in Meerkat's order, the full photo (sealed on disk, ADR-0005),
  the contact's reminders by date with recurrence, Email and Flexible, and overdue marks (#17,
  PR #49 and its follow-up), activities
  with the other participants as links (#16, PR #48), and notes (#15, PR #46). Activities and
  notes are newest first. All three show the UTC day, as Meerkat's web UI does. Phone rows offer Message and FaceTime in the long-press menu; email rows offer no FaceTime (#44,
  PR #54: iOS starts no call from an email FaceTime link). Snapshot file format
  version 8.
- Export compliance is settled (ADR-0006, PR #45): `ITSAppUsesNonExemptEncryption = NO`, no App
  Store in France for now, no BIS annual report.
- Installed on Jason's iPhone 17 Pro with `make device`, over the network: the build of PR #55
  (2026-12-06), with notes, activities, reminders and their Email and Flexible lines.
- Dev Meerkat server (#32), seeded by `make seed-dev` (#33): 1,008 made-up contacts, 1,447
  contact notes, 302 activities, 151 reminders. Use it for live checks; its access is in `CLAUDE.local.md`. `make live-check`
  takes about 45 minutes there (4 requests per contact at the rate limit).

## Next up
Plan to 1.0, approved by Jason 2026-12-04: the snapshot holds contact details (ADR-0004),
TestFlight starts after group 3, and password sign-in is in 1.0.
4. TestFlight: `[session]` #18 first build. Leave France out of App Store availability (ADR-0006).
5. Screens: `[pstack]` #20 birthdays, `[pstack]` #21 upcoming reminders, `[session]` #22 circle
   filter, `[pstack]` #23 journal, `[pstack]` #42 settings with the maps app choice,
   `[pstack]` #47 setting to merge notes and activities into one timeline (off by default).
6. Sign-in and errors: **Decide first** `[pstack]` #24 password sign-in, `[session]` #25 feature
   detection, `[session]` #26 rate limit and unreachable messages.
7. Release: `[session]` #27 privacy manifest, **Decide first** `[session]` #28 icon and listing,
   **Decide first** `[session]` #29 public repo and submission.
Not yet placed: `[session]` #39 live-check output when stdout is a file.

## Holds
- Jason's own Meerkat use is still on trial; it waits on meerkat-crm#345 (Mac CardDAV edits
  duplicate cards). That bug is in CardDAV, not the REST API this app uses.

## Unverified
- Jason checked reminders, activities, notes, a web-made note, VoiceOver, the largest text size
  and cellular with VPN on his phone (2026-12-06), on dev-server contacts, not his real ones.
- A contact page left open across local midnight keeps its old overdue marks until it redraws.
- Text sizes between Large and the accessibility sizes keep reminder labels side by side
  (PR #55); only Large and the largest were seen.
- Same-day notes: the app orders ties by id, newest first. Meerkat's web timeline keeps fetch
  order, so two web notes from the same day can appear in the other order there.
- ADR-0006 rests on reading CryptoKit as encryption within the OS; Apple has not said so. The
  first TestFlight upload (#18) shows whether App Store Connect skips the encryption questions.
- No test tells PhotoStore's write gate apart from download cancellation: removing the gate still
  passes `noWriteAfterClose`.
- The live UI photo step finds no photo in the first 12 rows about 1.4% of the time (estimate).
- With two current jobs, Meerkat copies the one with the latest start into the Work fields. That
  this is the first job under Employment History is read from the source, not seen on data.
- The refresh needs every Meerkat 1.8.0 contact key; an older server fails it. #25 covers this.
- `make live-check` after the compile/run split (#52, PR #53) was run only to its credentials
  check, not against the dev server. The run step executes the same binary as before.
- Reaching the server away from home without the VPN is untested.
- `make device` over Jason's VPN, away from home: the phone was not reachable (2026-12-05).
- `make device`: the Developer Mode message and the several-phones case are untested.
- The live UI test has no search step: the bottom search field took no focus in 2 of 6 runs (#4).
- The unit-test host hides the app UI by checking `XCTestConfigurationFilePath` (convention, not
  enforced).
- API facts still open (section 9 of `docs/meerkat-api-1.8.0.md`): the server timezone (probably
  UTC), whether all clients share one rate-limit bucket, and `/contacts/circles` with no circles.
