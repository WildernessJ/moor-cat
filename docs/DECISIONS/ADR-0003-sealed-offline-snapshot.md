---
status: Accepted
date: 2026-12-03
deciders: Claude (pstack run on the offline cache); Jason to confirm at review
phase: —
---

# ADR-0003: The offline snapshot is a sealed file, keyed by the account's credentials

## Context

ADR-0002 made the offline cache "the `Directory` value, saved to disk". The file holds personal
contact data. One device can sign out of one account and into another. A delete at sign-out can
fail, and a save that is still running can finish after the delete. The rule in CLAUDE.md keeps
the server URL and the token out of files.

## Decision

The app saves the last downloaded `Snapshot` (directory and fetch time) to
`Application Support/Snapshot/directory.sealed`. `SnapshotFile` is the only code that knows the
format: a header, then an AES-GCM box of a binary property list. The key is
HKDF-SHA256 of the token, salted with the server URL. The app derives the key when it needs it
and never stores it. A file that the current key cannot open loads as "no cache" and is removed.
The first refresh of a session reads the file before it goes to the network, in the same task.

## Alternatives considered

- **A: a plain file, deleted at sign-out.** Account isolation then depends on every delete
  succeeding and on no late write. A failed delete shows one account's contacts to the next.
- **B: a random key in the Keychain item.** Same isolation, but the Keychain item changes shape,
  which signs out every existing install once, and a new sign-in with the same token loses the
  cache.
- **C: the Caches folder.** iOS can empty it under storage pressure, which defeats the purpose.
- **D: read the file synchronously at launch.** The unit-test host would touch the real container.

## Consequences

- **Positive:** another server, another token or a signed-out app cannot read the file, even if
  a delete fails or a write lands late. No server URL or account name is on disk. A damaged or
  old-format file fails closed.
- **Negative / trade-offs:** a new token for the same account loses the cache until the next
  refresh. A format change needs a version bump (convention, not enforced: a new optional field
  would read old files without an error). The file is excluded from backup, so a restored phone
  starts without contacts until its first refresh.

## Confirmation

`SnapshotFileTests` and `AppModelTests` check that another account's key cannot open the file,
that damaged files load as no cache and are removed, and that a sign-out removes the file.

## Links

- Source handoff / PR: https://github.com/WildernessJ/moor-cat/pull/9
- Related ADRs: ADR-0002
