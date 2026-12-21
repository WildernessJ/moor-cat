---
status: Superseded by ADR-0019 (2026-12-21)
date: 2026-12-18
deciders: Jason
phase: —
superseded-by: ADR-0019
---

# ADR-0014: Stay on upstream Meerkat, and ship 1.0 whatever upstream does

## Context

Upstream Meerkat (`meerkatcrm/meerkat-crm`) has had no merge since 2026-11-16 and no release
since 1.8.0 (2026-11-10). Issues and pull requests since mid-November have no answers. A
maintainer said on 2026-12-17 in meerkat-crm#256 that the project is moving forward. Upstream
`main` holds changes that no release has: the photo delete endpoint (#114), thumbnails as
files and new user-settable keys (#85). Moor Cat 1.0 needs none of them.

## Decision

Do not fork Meerkat. Moor Cat targets upstream releases, 1.8.0 and later (ADR-0012), and ships
1.0 whatever upstream does. Before 1.0 it accepts the thumbnail format on upstream `main` as
well as 1.8.0's (#118), so a later release does not break 1.0. Jason asked in meerkat-crm#256
(2026-12-18) for a release from `main` and offered to test pre-releases. Trigger to
reopen this decision: no upstream merge or release by 2027-01-31.

## Alternatives considered

- **A — Fork the server:** frees Moor Cat from upstream's pace, but makes Jason maintain a Go
  server and web frontend, and a client built for one person's fork has almost no users.
- **B — Hold 1.0 until upstream shows activity:** ties the release to a project that may stay
  quiet. A self-hosted 1.8.0 keeps working whatever upstream does, so users lose nothing if
  upstream stops.
- **C — Move to the Mycorrhizal fork:** it will not merge back into Meerkat (meerkat-crm#256)
  and its API was not checked.

## Consequences

- **Positive:** 1.0 ships soon; no server to maintain; a frozen upstream API is the easiest case
  for a client.
- **Negative / trade-offs:** #114, #85, OIDC sign-in (meerkat-crm#348) and Jason's CardDAV
  problem (meerkat-crm#345) wait on upstream, maybe for a long time.

## Confirmation

Manual review at the trigger date: check upstream merges and releases.

## Links

- meerkat-crm#256. Related: ADR-0012, #85, #114, #118.
