# Moor Cat privacy policy

_Effective: 2027-01-01_

Moor Cat is an iPhone client for a Meerkat CRM server that you run or choose. The developer of
Moor Cat collects no data about you or your contacts. Beta testers: see TestFlight below.

## Where your data goes

- Moor Cat sends requests only to the Meerkat server address that you enter at sign-in. That
  server stores your data. The developer of Moor Cat does not run it and cannot read it.
- In version 1.2 and later, you can sign in with your browser. Moor Cat then opens a web page over
  the app, at the address that your Meerkat server gives. The page shares cookies with Safari. What
  you type there goes to that page and not to Moor Cat. If you use single sign-on, the page can send
  you to your sign-in provider.
- Moor Cat has no analytics, no crash reporting, no advertising and no third-party code. It
  does not track you.
- When you tap an address, phone number or email address, Moor Cat gives that value to the app
  you chose (for example Maps, Messages, FaceTime or Mail). That app's own privacy policy then
  applies.

## What stays on your iPhone

- Your server address and your API token are kept in the iOS Keychain.
- A copy of your Meerkat data and contact photos is kept on your iPhone, encrypted, so that
  you can look people up when the server is not reachable. It is not included in iCloud or
  computer backups.
- In version 1.1 and later, the app keeps a second, smaller encrypted copy on your iPhone for the
  widgets. It holds names, birthdays and reminders, and nothing else. It is not included in backups.
  A widget that you put on your Lock Screen shows those names and reminders there.
- A few display settings (your maps app, the contact history layout and which tabs show) are
  kept in the app's own settings storage.

When you sign out, Moor Cat deletes the token, the server address and every copy of your data
from your iPhone.

## TestFlight

If you test a beta version through TestFlight, Apple gives the developer crash reports, usage
counts such as the number of sessions, and any feedback or screenshots that you send. Check a
screenshot for personal data before you send it. Apple's privacy policy applies to TestFlight.

## Changes and contact

If this policy changes, the new version is published at this address with a new date. For
questions, open an issue at https://github.com/WildernessJ/moor-cat/issues.
