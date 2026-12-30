---
status: Accepted
date: 2026-12-30
deciders: Claude (pstack run on issue #195); Jason to confirm at review
phase: —
---

# ADR-0028: A bulk edit sends only the change, with no fresh GET, and a refresh follows it

## Context

Meerkat 2.0 can make one change to 1 to 1000 contacts with `POST /contacts/bulk-update` (#195). ADR-0004
says that a write starts from a fresh `GET` of the contact, and ADR-0011 adds a second `GET` as a conflict
check. Both exist because a `PUT` replaces the full contact, so an old copy can erase a newer edit.

The reply holds two counts: how many contacts changed, and how many kept a value of their own. It does not
name them. Meerkat can also change the current job of a contact, or make one, when the organization,
department, job title or role changes.

## Decision

The app sends the change and the ids of the contacts, and no field of any contact. It reads nothing first.
Meerkat applies the change to what it holds at that time, to all the contacts or to none.

After a success, after a lost reply and after a 404, the app refreshes. A refresh that already runs may
have read the server before the change, so the app waits for it and starts another, as it does after a
restore from the trash.

Try Again sends the same request. Each part of it names a state and not a step, so a second request finds
nothing to change. The result then says that an earlier try may have made the change, because Meerkat
reports 0 changed contacts.

## Alternatives considered

- **A: a GET and a PUT for each contact.** This follows ADR-0011 and also works on Meerkat 1.8.0. But it
  costs three requests for each contact against a limit of 100 a minute, and a failure in the middle
  leaves some contacts changed.
- **B: change the snapshot from the request.** It needs no refresh. But the app would have to copy
  Meerkat's rules for circles, first addresses and jobs, and the ids of new jobs would still be missing.

## Consequences

- **Positive:** one request for up to 1000 contacts, and no old copy that can overwrite an edit.
- **Negative / trade-offs:** there is no conflict check. With Replace Existing Values, a value that another
  client wrote a moment before is lost. The app asks before it sends such a change. The list shows the old
  values until the refresh ends. Meerkat 1.8.0 has no such request, so the app offers nothing there.

## Confirmation

`BulkEditTests` checks the body, the limits, Try Again and the refresh. `make live-check` with writes on
Meerkat 2.0 sends each kind of change twice and checks both test contacts with a `GET` each time.

## Links

- Issue #195. Related ADRs: ADR-0004, ADR-0011, ADR-0023.
