---
status: Accepted
date: 2026-12-18
deciders: Claude (pstack run on issue #118); Jason to confirm at review
phase: —
---

# ADR-0015: Thumbnails sent as paths are fetched after each refresh, paced under the rate limit

## Context

Meerkat 1.8.0 sends each contact's 48×48 thumbnail inside `GET /contacts` as a base64 data URL.
Upstream `main` (commit `730c9f7`, not released on 2026-12-18) sends a path instead,
`/api/v1/contacts/<id>/profile_picture?thumbnail=true&v=<version>`. `v` is new with each picture.
The app read only the data URL, so the next Meerkat release would remove every list thumbnail
without an error (#118). A path costs one request per contact. Meerkat's limiter gives each IP a
bucket of 500 requests that refills one every 600 ms, and refreshes and edits use the same bucket.
ADR-0005 rejected prefetching full photos for the same reason.

## Decision

`Person.thumbnail` is a typed value: none, inline (a data URL, or a local upload), fetched, or
pending. A pending thumbnail keeps the picture the row showed before. The wire parse accepts only
this contact's exact path, keeps the version, and the client builds the request itself, so the
token goes only to the signed-in server. Each refresh keeps a fetched thumbnail when its version
is unchanged, so a steady state sends no thumbnail requests. After each successful refresh,
`AppModel` fetches the pending thumbnails in list order: 50 at once, then one per second, slower
than the bucket refills. It lands them in batches of 20 through the patch path of ADR-0011. A 429
or a lost connection stops the fill until the next refresh. Snapshot format 13 stores the
thumbnail and its version.

## Alternatives considered

- **A: fetch on demand as rows appear.** Fewer requests for a user who never scrolls, but fast
  scrolling sends bursts, and the offline list keeps only the rows that were seen.
- **B: build the thumbnail from the full photo.** One request per contact as well, each much
  times larger, and it mixes the thumbnail into `PhotoStore` (ADR-0005).
- **C: fetch every thumbnail inside the refresh.** About 1,000 requests before the list updates,
  and a 429 fails the whole refresh.
- **D: follow the path the server sends.** Simpler, but the token would go to any URL in a reply.

## Consequences

- **Positive:** both server versions show thumbnails. After a server upgrade the rows keep their
  old pictures until the new ones land. Edits keep working during a fill.
- **Negative / trade-offs:** a first fill of 1,000 thumbnails takes about 16 minutes. Many
  returns to the app within one minute each start a new burst of 50 and can reach a 429; the app
  then pauses as it does for any 429. Up to 19 fetched thumbnails can wait for their batch.

## Confirmation

`ThumbnailFillTests` (order, batches, 404, 429, sign-out, carry-over, a 1.8.0 server sends no
thumbnail requests, the pacing never drains a simulated bucket), the wire and snapshot tests in
`MeerkatClientTests` and `SnapshotFileTests`, and `make live-check`, which fetches every
thumbnail path on the server.

## Links

- Issue #118. Related ADRs: ADR-0005, ADR-0011, ADR-0014.
