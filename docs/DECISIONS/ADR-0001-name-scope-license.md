---
status: Accepted
date: 2026-12-02
deciders: Jason
phase: —
---

# ADR-0001: Name, scope, code provenance and license

## Context

Meerkat CRM is a self-hosted, MIT-licensed CRM with a REST API, which makes a phone client
possible. Moor Cat is that client. It is meant for any Meerkat user, not only Jason, and it ships
on the App Store (`docs/GOALS.md`).

A third-party iOS client by LeoKlaus exists (meerkat-crm#107, opened 2026-04-14). It has had no
activity for about eight months, and its app and API wrapper were published without a license.
The Meerkat maintainer allows the Meerkat name and logo only on open-source clients, and forbids
calling any client "official".

Meerkat's published `docs/openapi.json` documents only the notes endpoints (3 paths). The server
registers about 110 routes in `backend/routes/routes.go`.

## Decision

- **Name:** the app is **Moor Cat**. Its branding does not use the Meerkat name or logo, and it is
  never called "official".
- **Scope:** a native SwiftUI iPhone app that talks only to the user's own Meerkat server over its
  REST API. The first release is read-only and keeps an offline cache.
- **License:** open source under the MIT license, copyright WildernessJ.
- **Code provenance:** no code from LeoKlaus's unlicensed app or wrapper. For endpoints that
  `docs/openapi.json` does not document, the API reference is Meerkat's own source. Code taken
  from Meerkat keeps its MIT notice.

## Alternatives considered

- **A — Apache 2.0:** adds an explicit patent grant. Not chosen: the patent clause matters little
  for a small client, and the license is longer and asks for change notices.
- **B — MPL 2.0:** keeps changes to Moor Cat's files open, and works on the App Store. Not chosen:
  Jason does not need forks to stay open.
- **C — GPL v3:** strong copyleft. Not chosen: many people hold that Apple's App Store terms
  conflict with the GPL (VLC was removed from the App Store in 2011 after a GPL complaint), and it
  blocks a closed paid module later.
- **D — Build on LeoKlaus's client:** not chosen: it has no license, so its code cannot be reused.

## Consequences

- **Positive:** the app qualifies for the Meerkat name under meerkat-crm#107, if Jason wants it
  later. Contributors know the terms. Paid extras later (a closed module, a hosted notification
  relay) stay possible.
- **Negative / trade-offs:** anyone can ship a closed-source fork, including on the App Store.
  The undocumented API can change between Meerkat releases without notice, so the app needs a
  stated minimum server version.
- A closed paid module could fall outside meerkat-crm#107's permission. Ask the Meerkat maintainer
  before using the Meerkat name in that case.

## Confirmation

`LICENSE` at the repo root holds the MIT text. Manual review: any file copied from Meerkat keeps
Meerkat's copyright notice, and nothing comes from LeoKlaus's client.

## Links

- meerkat-crm#107
