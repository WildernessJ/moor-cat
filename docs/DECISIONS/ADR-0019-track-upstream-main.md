---
status: Accepted
date: 2026-12-21
deciders: Jason
phase: —
supersedes: ADR-0014
---

# ADR-0019: Track upstream Meerkat `main` on a test server, and contribute upstream

## Context

ADR-0014 said: do not fork Meerkat, and reopen the decision if upstream has no merge or release
by 2027-01-31. Its context was a quiet upstream, with no merge since 2026-11-16.

That context changed. From 2026-12-18 to 2026-12-21 the maintainer merged about 30 pull requests
into `main`. They include the fixes that Jason asked for: macOS and iOS Contacts edit in place
(meerkat-crm#365, for #345), yearless birthdays with Apple clients (#366, for #336), an API token
as the CardDAV password (#367), and device-authorization sign-in for native apps (#370, for
#348). They also move every REST endpoint to huma operations (#385 to #394) and add a trash for
deleted contacts (#373). No release includes them; the last release is still 1.8.0.

Upstream publishes container images only from `v*` tags. To test `main`, we must build it from
source.

Jason saw how upstream received an outside contributor's batch of pull requests on 2026-12-14:
upstream merged the three small fixes and closed the six that added scope (a LinkedIn sync, a
Postgres and Vercel deployment).

## Decision

Stay on upstream Meerkat releases (ADR-0012), as ADR-0014 said. Do not run a diverging server
fork. Run a test server of upstream `main`, built from source, and rebuild it each week when
`main` moves. After each rebuild that moves `main`, run `make live-check` against it. This finds
what a coming release would break in the app before the release. Contribute to upstream: test
upstream fixes on real Apple devices and report the result on the issue, and send small pull
requests that fix a bug in the current scope. Make a GitHub fork of `meerkatcrm/meerkat-crm`
only to send those pull requests, and keep it level with upstream `main`. Build the app's
support for new upstream features against the release tag, not `main` (as #85 says).

## Alternatives considered

- **A — Stay as ADR-0014 said, and wait for a release:** costs nothing, but the app learns
  about breaking API changes only when users update their servers.
- **B — A GitHub fork that syncs `main` and builds images with Actions:** gives an image that
  any machine can pull, but adds a sync workflow and a package to maintain. The test server is
  the only user of the image, so a build on that server does the same with less.
- **C — A diverging server fork:** rejected in ADR-0014 for the same reasons: a Go server and
  web app to maintain, and a client for one person's fork has almost no users.

## Consequences

- **Positive:** the app sees upstream API changes, such as the huma migration, before a release.
  Upstream gets tests on real iPhones and Macs, which its pull requests list as not verified.
- **Negative / trade-offs:** one more server to keep. The weekly rebuild reports only through a
  server notification; nobody acts on it unless a session runs live-check. The rebuild runs
  upstream migrations on the test database, which cannot go back; the rebuild keeps a copy of the
  database from before each rebuild.

## Confirmation

Manual review: each `/checkpoint` notes the `main` commit that the test server runs and the last
live-check against it.

## Links

- Supersedes ADR-0014. Related: ADR-0012, ADR-0009, #85, #145.
- Upstream: meerkat-crm#256, #336, #345, #348, #365, #366, #367, #370, #385 to #394.
