# Goals — Moor Cat

Confirmed by Jason, 2026-12-02.

## Goals
- Moor Cat is a public, open-source iPhone client for any self-hosted Meerkat server. It ships on
  the App Store.
- It covers the features people use every day: contacts, relationships, notes, activities,
  reminders, birthdays, circles, employment history and profile pictures.
- The first release is read-only. Editing comes in a later release.
- It keeps an offline cache, so a user can look up people when the server is not reachable.
- It signs in with the method the server uses: password, OIDC or an API token.
- It states a minimum Meerkat version and tells the user when their server is older.
- It talks only to the user's own Meerkat server. It uses no third-party services and no
  analytics.
- It is free. All app functions work without payment.

## Not now
- Server administration: imports, webhooks, user management, CardDAV and calendar setup. The
  Meerkat web UI does these.
- An optional donation that unlocks extras unrelated to app functions, such as alternate app
  icons.
