---
status: Accepted
date: 2026-12-04
deciders: Claude (pstack run on issue #14); Jason to confirm at review
phase: —
---

# ADR-0005: Full photos are sealed files, one per photo, fetched on demand

## Context

Issue #14 adds each contact's full photo (400×400 JPEG) to the contact page, and the photo must
show offline. The snapshot (ADR-0003) is one sealed file that every refresh rewrites, so it cannot
hold about 1,000 photos. Meerkat sends no ETag, but it gives the photo a new `photo` filename on
every upload. The server allows 100 requests per minute per IP, and the refresh uses the same
limit. A photo download can finish after sign-out.

## Decision

The snapshot stores each contact's `photo` name (format version 4). `PhotoStore`, one per
account, fetches a full photo only when a contact page asks for it. It saves each photo as one
AES-GCM sealed file in `Application Support/Snapshot/Photos/`. The keys are derived from the
credentials, as in ADR-0003, and are never stored. The file name is an HMAC of the contact id and
the photo name, and the file name is part of the authenticated data. There is no index: after
each successful refresh, the store deletes every file that the new snapshot does not name.
Sign-out closes the store under the lock that guards each write, then deletes the folder.

## Alternatives considered

- **A: photos inside the snapshot file.** Each refresh would rewrite tens of megabytes.
- **B: the server's filenames plus an index file.** The index is a second state that must agree
  with the folder, and the server's names would be on disk.
- **C: `URLCache` or the Caches folder.** Not encrypted, keyed by a URL that holds the server
  address, and iOS can empty it. ADR-0003 rejected the same options for the snapshot.
- **D: prefetch every photo after a refresh.** Up to 1,000 requests against the shared rate limit.

## Consequences

- **Positive:** another account cannot find or open the files. No photo file is written after
  sign-out. A changed photo gets a new file, and the next refresh removes the old one.
- **Negative / trade-offs:** offline, a contact page that was never opened shows only the
  thumbnail. A large account can keep tens of megabytes of photos in Application Support.

## Confirmation

`PhotoStoreTests` (offline read, no write after close, pruning, other account's key, file names
that reveal nothing) and `AppModelTests` (sign-out removes photos, a damaged snapshot keeps them).

## Links

- Source handoff / PR: https://github.com/WildernessJ/moor-cat/pull/40
- Related ADRs: ADR-0003, ADR-0004
