<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Moor Cat app icon">
</p>

<h1 align="center">Moor Cat</h1>

<p align="center">
  A native iPhone app for your self-hosted <a href="https://github.com/meerkatcrm/meerkat-crm">Meerkat CRM</a>.<br>
  Look up people and the people around them: their families, partners, friends and colleagues.
</p>

Moor Cat is an independent, open-source client. It is not an official Meerkat app, and the
Meerkat project does not make or support it. It is free, with no ads, no tracking and no account
other than the one on your own server.

<p align="center">
  <img src="docs/images/contacts.png" width="260" alt="Contact list">
  <img src="docs/images/contact.png" width="260" alt="Contact page">
  <img src="docs/images/relationships.png" width="260" alt="A contact's relationships">
</p>
<p align="center">
  <img src="docs/images/birthdays.png" width="260" alt="Birthdays">
  <img src="docs/images/reminders.png" width="260" alt="Reminders">
  <img src="docs/images/edit.png" width="260" alt="Editing a contact">
</p>

The screenshots show made-up people from a test server.

## What it does

- **Contacts.** One search finds contacts (by name, email, phone number or relative), activities,
  and notes, both on contacts and in the journal. Filter the list by circle,
  and sort it by name or by when each contact was added.
  Archive and unarchive a contact. A filter shows archived contacts.
  On Meerkat 2.0, select many contacts and change them all at once: add or remove circles, fill in a
  field such as the organization, archive or unarchive.
- **Contact pages.** Phone numbers, emails, addresses (opened in the maps app you choose), web
  links, custom fields, the profile photo, employment history, notes, activities, reminders and
  completed reminders. On Meerkat 2.0, also life events, such as
  anniversaries, gifts (ideas, and what you gave and received), and photos of notes and activities.
- **Field settings.** Choose which contact fields show, name your custom fields, and show or hide
  empty fields. These settings belong to your Meerkat account, so the web app follows them too.
- **Relationships.** Each contact's family, partners, friends and colleagues, with their gender
  and birthday. Tap a relative to go to their page.
- **Birthdays.** Upcoming birthdays and ages, including relatives who are not contacts of their
  own. A contact's yearly birthday reminder follows a birthday edit, and a switch turns it on or off.
  On Meerkat 2.0, the list follows your account's birthday filter, which you can change in Settings.
- **Reminders.** Overdue and upcoming reminders, with a badge for the ones due today or earlier.
  Swipe to mark a reminder done, or to skip a recurring reminder to its next date.
- **Widgets.** Upcoming birthdays, and reminders that are due, on the Home Screen and the Lock
  Screen. They show the data of the app's last refresh. A tap opens the tab or the contact.
- **Activities.** Every activity, newest first, also those with no people. Search by title,
  description, location or a person's name.
- **Journal.** Notes that belong to no contact, with search.
- **Editing.** Create, edit and delete contacts, relationships, jobs, notes, reminders,
  activities, life events and gifts, and change profile photos (with a crop step). On Meerkat 2.0,
  remove a profile photo, and add a photo to a note or an activity. Deleting a contact asks first.
- **Trash.** On Meerkat 2.0, a deleted contact goes to the trash. In Settings, you can restore it,
  delete it for good, or empty the trash. On Meerkat 1.8.0, a delete is final.
- **Offline.** The app keeps an encrypted copy of your contacts on the phone, so you can look
  people up with no connection. A full-size photo is on the phone after you have seen it once.
- **Sign-in.** With your Meerkat username and password, or with an API token. On Meerkat 2.0,
  also in your browser: you approve the iPhone there. This works for single sign-on (OIDC) accounts
  too. With a password or the browser, the app gets its own API token and deletes it again when
  you sign out.
- **Password.** Change your Meerkat password in Settings. The iPhone stays signed in.

## Requirements

- An iPhone with iOS 26 or later.
- A Meerkat server, version 1.8.0 or later, at an `https://` address with a valid certificate,
  or an `http://` address on your own network (see below).
- A way to reach the server. The app connects directly to your Meerkat server, with no relay
  service in between. If the server is only on your home network, the app connects only when
  the iPhone is on that network, or away from home through a VPN such as Tailscale or WireGuard.
  To connect from anywhere without a VPN, the server must be on the public internet. With no
  connection, the app shows its saved copy of your contacts.
- An `http://` address works only for a server on your local network or your Tailscale
  network: a private IP address such as `192.168.1.20`, a Tailscale address such as
  `100.101.102.103`, a `.local` name, or a name with no dot. The app warns before it signs in,
  because the app does not encrypt the password, the token or your contacts. We recommend
  `https://` through a reverse proxy with a real certificate.
- With Tailscale, `tailscale serve` gives the server an `https://` address with a trusted
  certificate and no reverse proxy. Turn on MagicDNS and HTTPS certificates for your tailnet
  first.

## Limitations

### Limits of the app

- **Some web-app pages are not in the app yet:** most of Meerkat's settings (such as the
  language), duplicates and merge, and the network graph. They are planned after 1.0.
- **Editing, completed reminders and the trash need a connection.** Offline, the app shows your
  saved copy. It does not edit, and the saved copy does not hold completed reminders or the trash.
- **No notifications.** The app does not send reminder notifications. Meerkat sends reminders
  by email.
- **No server administration.** Imports, exports, webhooks, user accounts, and CardDAV and
  calendar setup stay in Meerkat's web app.
- **One account at a time.** The app signs in to one server and one account.
- **iPhone only**, in English.

### Limits that come from Meerkat 1.8.0

- **Relationships are edited from one side.** In Meerkat a relationship belongs to one contact.
  The other contact's page shows it, but you edit it on the contact that owns it, in the app as
  in the web app.

- **No way to remove a profile photo on Meerkat 1.8.0.** It can replace a photo but not remove it,
  in its API or its web app. On Meerkat 2.0, the app can remove it.
- **Single sign-on (OIDC) accounts paste a token on Meerkat 1.8.0.** There, an OIDC account signs
  in to Moor Cat with an API token from Meerkat's settings. On Meerkat 2.0, it can sign in with
  the browser.
- **An account that signs in only with single sign-on has no password,** so Change Password does
  not work for it.
- **A rate limit.** Meerkat accepts about 100 requests a minute. The first download of a large
  account, and its photos, takes longer for that reason. When the limit is reached, the app
  asks you to wait a minute.

## Privacy

Moor Cat talks only to your own Meerkat server. It collects no data, has no analytics and
uses no third-party services. The server address and the token stay in the iOS Keychain. See
[PRIVACY.md](PRIVACY.md).

## Build from source

You need Xcode 26.

```sh
make build   # builds for a generic iOS device, without signing
make test    # runs the tests on the iPhone 17 simulator
```

The Xcode project comes from `project.yml`. After you change that file, or add or remove a
source file, run `xcodegen generate` ([XcodeGen](https://github.com/yonaskolb/XcodeGen)) and
commit the regenerated project.

Decisions are recorded in [docs/DECISIONS](docs/DECISIONS/README.md).

## License

MIT. See [LICENSE](LICENSE).
