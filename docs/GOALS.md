# Goals — Moor Cat

Confirmed by Jason, 2026-12-02.

## Goals
- Moor Cat is a public, open-source iPhone client for any self-hosted Meerkat server. It ships on
  the App Store.
- It covers the features people use every day: contacts, relationships, notes, activities,
  reminders, birthdays, circles, employment history and profile pictures.
- The app does what a normal user can do in Meerkat's web app for the resources it shows. 1.0
  holds for the gaps a user meets often (contact delete, birthday reminders, archive, skip); the
  rest follow (Jason, 2026-12-18; ADR-0016, #126). Until 1.0, builds go to TestFlight only.
- It keeps an offline cache, so a user can look up people when the server is not reachable.
- It signs in with an API token, or with a password that it uses once to create an API token.
  OIDC sign-in comes later: Meerkat 1.8.0's OIDC flow cannot serve a native app.
- It detects server features it needs and tells the user when one is missing. Meerkat does not
  report its version through the API.
- It talks only to the user's own Meerkat server. It uses no third-party services and no
  analytics.
- It is free. All app functions work without payment.

## Not now
- Server administration: imports, webhooks, user management, CardDAV and calendar setup. The
  Meerkat web UI does these.
- An optional donation that unlocks extras unrelated to app functions, such as alternate app
  icons.
