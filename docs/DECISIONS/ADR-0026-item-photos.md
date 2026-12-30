---
status: Accepted
date: 2026-12-29
deciders: Claude (pstack run on issue #173); Jason to confirm at review
phase: —
---

# ADR-0026: Photos of notes and activities use the sealed photo store, and Save sends them last

## Context

On Meerkat 2.0, a note and an activity can each carry one image, with its own GET, POST and DELETE
(#173). The image is a JPEG of at most 1600×1600 pixels. The lists of notes and activities give only
its file name, which is new after each upload. ADR-0005 keeps the photos of contacts in sealed files.
An upload or a delete also changes the `UpdatedAt` of the note or activity, and the conflict check of
ADR-0011 counts any change of `UpdatedAt` as a change by someone else.

## Decision

`PhotoStore` holds these images too. A `PhotoKey` names each picture: a contact, or a note or an
activity, together with the server's file name. The snapshot stores the file name (format 18). The app
downloads an image when a view first shows it, and keeps it for offline use. When a picture is replaced
or removed, or its record is deleted, the app deletes the file at once.

In the editor, a new photo or a removal waits for Save, as in Meerkat's web app. `RecordEditor` saves
the record first and then sends the photo change. If only the photo changed, it sends no PUT. If the
photo change fails, the saved record becomes the editor's starting copy, and Try Again sends only the
photo.

## Alternatives considered

- **A: send the photo when the user picks it, as for a contact's photo.** `UpdatedAt` moves while the
  form is open, so the next Save reports a conflict that the user made. A new note has no id yet, so it
  could not have a photo.
- **B: download every image after a refresh.** One request for each image against the shared rate
  limit, for images that the user may never look at. ADR-0005 rejected the same for contact photos.
- **C: show the images only online.** Less code in the store, but a contact page that the user saw
  before would lose its pictures offline.

## Consequences

- **Positive:** one store, one key and one set of rules for every picture. A failed photo never makes a
  second note.
- **Negative / trade-offs:** offline, an image that was never shown has a placeholder. A fast scroll
  through many images that are not on the phone sends one request for each. An image can take some
  megabytes, so the photo folder can grow more than with contact photos alone. A photo change has no
  conflict check: the last one wins.

## Confirmation

`ItemImageTests` (order of the requests, no PUT for a photo alone, Try Again, removal, sign-out),
`PhotoStoreTests` (names of contact files unchanged, names of the other files distinct),
`SnapshotFileTests`, and `make live-check`, which compares the names, fetches each image and, with
writes on Meerkat 2.0, adds, replaces and removes a photo.

## Links

- Issue #173. Related ADRs: ADR-0004, ADR-0005, ADR-0011, ADR-0023.
