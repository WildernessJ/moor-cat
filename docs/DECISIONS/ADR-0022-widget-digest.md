---
status: Accepted
date: 2026-12-27
deciders: Claude (issue #143, design by the lead session); Jason to confirm at review
phase: —
---

# ADR-0022: Widgets read a small sealed digest in an App Group, never the snapshot

## Context

The widgets show upcoming birthdays and the reminders that are due (#143). A widget runs in its own
process, an app extension. It can't read the app's container or the app's Keychain items. The
snapshot (ADR-0003) is a file in the app's container, with a key that the app derives from the API
token.

iOS also asks a widget for its content while the phone is locked. The snapshot has complete file
protection, so no process can read it then.

## Decision

The app writes a second, small file for the widgets: the digest. `WidgetDigest` holds only what the
widgets draw.

- For a birthday: the name, the date and the contact to open.
- For a reminder: the day, the message, the contact's name and the contact to open.

The digest holds no answer that depends on the day. A widget computes the order, the days left and
the count for the day it shows. It is right on later days too, when nobody opened the app.

`WidgetDigestStore` seals the digest with AES-GCM and saves it in the App Group container, out of
backups. The app derives the key from the credentials, as it does for the snapshot, but with another
label. The key can't open the snapshot, and the token can't be computed from it. The key's bytes are
in one Keychain item in the App Group's access group. The item stays on this device. The credential
item stays in the app's own access group, and the snapshot does not move.

`AppModel` is the only writer. It publishes each time its snapshot changes, on the main actor and
with no suspension. No write can finish after a sign-out. A sign-out or a change of account deletes
the key and the file.

The Debug app and the Release app have separate App Groups. The build setting `MOORCAT_APP_GROUP`
feeds the entitlements and the `Info.plist` key that the code reads.

A tap opens a `moorcat-widget://` URL. iOS gives a widget's URL to the app that holds the widget, so
the scheme is not registered, and no other app can open such a URL.

## What the weaker protection exposes

The snapshot is readable only while the phone is unlocked. The digest is readable from the first
unlock after a restart until the next restart. In that state, an attacker who can read the phone's
files and its Keychain gets the names, birthdays and reminder messages in the digest. The attacker
does not get phone numbers, addresses, notes, photos or anything else in the snapshot from the
digest.

The credential item in the Keychain already has this protection (`KeychainItem`). Such an attacker could
read the API token before this change too.

A widget on the Lock Screen shows names and messages to anyone who sees the phone. The user adds that
widget by hand. The widgets mark names and messages as privacy sensitive, so iOS can hide them while
the phone is locked, by the user's settings.

## Alternatives considered

- **A: move the snapshot and its key to the App Group.** One file and one format. But the extension
  then holds the token or a key to everything, the snapshot needs the weaker protection, and an
  update must move the file and the Keychain item. The extension also has to decode the whole
  directory, and iOS limits an extension's memory.
- **B: plain JSON or `UserDefaults` in the App Group.** Less code. A file that a sign-out fails to
  delete stays readable. Shared `UserDefaults` also need the reason `1C8F.1` in a privacy manifest.
- **C: the extension asks the server.** Fresh data, but the extension needs the token, and each widget
  spends the shared rate limit. The issue rules it out.
- **D: a framework for the shared code.** The extension needs a few small files. Both targets compile
  them.

## Consequences

- **Positive:** the extension has no token, no server address and no network code. A failure in the
  widgets' storage is logged and changes nothing in the app.
- **Negative / trade-offs:** the widgets show the data of the app's last refresh. There is a second
  sealed format with its own version. A widget gets seven days
  of content at a time. After a change of time zone, its days change at the old midnight until
  iOS or the app reloads it.
- **ADR-0010 checked:** its trigger "an App Group" was met. "Data Not Collected" still holds, because
  the digest stays on the device. No target uses shared `UserDefaults`, so the app's manifest does
  not change. The extension calls no required-reason API (imported symbols of a Release build,
  2026-12-27), so it has no manifest of its own.
- **ADR-0006 checked:** the encryption is CryptoKit again, and the extension sets
  `ITSAppUsesNonExemptEncryption` to `NO`.
- **App Intents (#142) stay open.** An App Intent can run in the app's own process, where it can read
  the snapshot. This ADR does not decide where #142 reads its data.

## Confirmation

- `WidgetDigestTests` compares a digest with the Birthdays and Reminders tabs for 800 days in a row,
  a leap day included.
- `WidgetPublisherTests` checks that a sign-out leaves no key and no file, also when a refresh or an
  edit finishes later.
- `WidgetKeychainTests` checks that the credential item is not in the App Group.
- `WidgetUITests` (in `make live-ui-test`) adds the widgets to a simulator's Home Screen and taps them.
- That the extension compiles no network or credential code is a convention, not enforced:
  `project.yml` lists its files.

## Links

- Issue: #143. Related: #61 (the badge), #142 (App Intents).
- Related ADRs: ADR-0003, ADR-0006, ADR-0010, ADR-0007 (which tab shows)
