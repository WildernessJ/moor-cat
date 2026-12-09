# Pitfalls — Moor Cat

- **Meerkat's `main` branch has endpoints that no release has.** A fresh clone of
  `meerkatcrm/meerkat-crm` is on `main`, which has routes that 1.8.0 lacks, such as
  `DELETE /contacts/:id/profile_picture` (2026-12-09). Run `git checkout v<ver>` before you read
  `backend/routes/routes.go` or a handler, and check the oldest supported tag (ADR-0009) as well.

- **SwiftUI hyphenates long words at large text sizes, and has no public switch to stop it.**
  A host name or other identifier can show hyphens that are not in it. Use `HostNameText`
  (`SettingsView.swift`) or its method: `.typesettingLanguage(Locale.Language(identifier: "zxx"))`
  turns hyphenation off (#84). In a scratch render, `UIWindow(frame:)` is deprecated in iOS 26 and
  fails the build. Use `UIWindow(windowScene:)` with the test host's scene, and keep the window at
  phone height: a 4000-point window drew blank.

- **A throwaway Meerkat on Unraid needs SWAG's network and a name without dots.** Run
  `docker network connect holdy-bridge <name>` after `docker run`, or SWAG answers 502. The SWAG
  certificate is `*.home.example.org`, which covers one level only, so `meerkat-v1.6.0.home.example.org`
  fails TLS. Use `meerkat-v160` (2026-12-09).
