# Meerkat CRM 2.0.1 REST API: changes since 1.8.0

Source: tag `v2.0.1` (commit `eae0ede9e9d23171e26091ab2c30db7e1a6776b2`, 2026-12-27), `backend/`.
All file:line references are relative to `backend/`. Everything here was read from the source unless
marked **(inferred)**. The error examples in §2 come from the tag's own validation code, run in a local
Go test on a copy of the source. A 2.0.1 server (2026-12-28) confirmed `hidden_contact_tabs` in §1, the
two `emails` examples in §2.4, and the writes that `make live-check` makes.

This file lists only what changed for the endpoints that Moor Cat uses or will use. For everything
else, `docs/meerkat-api-1.8.0.md` still applies. "1.8.0 §4.1" means section 4.1 of that file.
`v2.0.0` and `v2.0.1` have the same `backend/`: only the Dockerfile and one picture differ.

Meerkat's `docs/openapi.json` describes the REST API at this tag, except the routes registered directly
in `routes/routes.go:48-89`, such as `/login`.

## 1. Tell 2.0 from 1.8.0
- `GET /users/me` always has the key `hidden_contact_tabs` in 2.0 (user_settings_controller.go:117,
  no `omitempty`, never `null`). 1.8.0 does not have it. The app uses this key (ADR-0023).
- No reply has a version. `/health` still reports `"version": "0.1.0"` (health_controller.go:47).
- Without sign-in: `GET /api/v1/auth/config` answers 404 in 1.8.0 (§13).

## 2. Serialization and errors

### 2.1 What changed in every reply
2.0 replies come from separate response types, not from the database models.

| | 1.8.0 | 2.0.1 |
|---|---|---|
| `DeletedAt` | on each row, always `null` | **gone** from every type |
| `contact` inside a note or reminder | always there, with empty values | **gone** |
| Lists such as `emails` or `circles` | could be `null` | always `[]` when empty |
| `custom_fields` on a contact | could be `null` | always an object, `{}` when empty |
| `relationships` on a contact | always there, `null` or `[]` | **key absent** when not loaded or empty |
| `related_contact`, `source_contact`, activity `contacts` | full contact with empty values | small objects (§2.2) |
| `details.id` in a 404 | string, `"12"` | **number**, `12` |

Not changed: `ID`, `CreatedAt` and `UpdatedAt` keep their names and capitals. Times are RFC 3339 with
optional fractional seconds. Text fields are `""` when empty. Success statuses are the same as in
1.8.0 for every endpoint in 1.8.0 §8.

### 2.2 Keys of each type
- **Contact** (contact_controller.go:98-143, 228-255). Added: `pronouns`, `note`, `immich_person_id`
  (strings). `photo_thumbnail` is now on every contact reply, also on a single contact, and it is a
  path, not a picture (§7). Removed: `anniversary`, `DeletedAt`. The five association keys
  (`relationships`, `activities`, `notes`, `reminders`, `employment_histories`) are absent when they
  are not loaded or are empty.
- **Relationship** (:146-161). Added: `start_date`, `end_date`. `related_contact_id` is still
  nullable. `related_contact` has only `ID firstname lastname gender birthday`. `source_contact` has
  only `ID firstname lastname`.
- **Note** (note_controller.go:65-73). Added: `image` (string). `contact_id` is still nullable.
- **Activity** (activity_controller.go:69-89). Added: `end_date` (time or `null`) and `image`
  (string). Each entry of `contacts` has only `ID firstname lastname nickname circles`. `contacts` is
  absent when the activity has no contacts, and where it is not loaded.
- **Reminder** (reminder_controller.go:86-114). `by_mail` and `reoccur_from_completion` are never
  `null`: a stored null reads as `false` and `true`. `contact_id` is never `null`. `last_sent` is
  still nullable.
- **Completion** (:134-142). Same keys without `DeletedAt`. `reminder_id` can be absent.
- **Job** (contact_controller.go:203-215). Same keys without `DeletedAt`.

### 2.3 Request bodies
- A body ignores keys that it does not know (api/api.go:126-130). So a client can send back a whole
  contact, and an `anniversary` in it is dropped with no error.
- **The exception:** the entries of `emails`, `phones`, `urls`, `impps` and `addresses` refuse an
  unknown key (contact_controller.go:83-86).
- `null` is allowed for an optional key. A value of the wrong type is refused. A `null` value inside
  `custom_fields` is refused too, which 1.8.0 read as `""` **(1.8.0 side inferred)**.
- A body with a `Content-Type` that is not JSON is refused. No `Content-Type` is read as JSON.

### 2.4 Error envelope
The envelope and the codes are those of 1.8.0 §7 (errors/middleware.go:14-25). Validation still
answers **400**, not 422 (api/api.go:184-236). What changed is `details`:

**`VALIDATION_ERROR`.** `details` maps a field to a message. The field is now the **JSON key**.
1.8.0 used the Go name (`Firstname`, `NewPassword`).

```json
{ "error": { "code": "VALIDATION_ERROR", "message": "Request validation failed",
             "details": { "firstname": "firstname is required" } },
  "request_id": "…", "timestamp": "2026-12-28T10:00:00Z" }
```

| Request | `details` |
|---|---|
| `lastname: 3` | `{"lastname": "expected string"}` |
| `birthday: "12/01/2000"` | `{"birthday": "birthday must be in YYYY-MM-DD format (use --MM-DD if year unknown)"}` |
| a bad address in `emails[0].value` | `{"value": "value must be a valid email address"}` |
| an unknown key in an `emails` entry | `{"emails[0].label": "unexpected property"}` |
| `emails: [{"type": "home"}]` | both `emails[0].value` and `value` |
| `remind_at: "2026-12-28"` | `{"remind_at": "remind_at is required"}` (a time must be full RFC 3339) |
| `?skip=maybe` | `{"skip": "invalid boolean"}` |

A bad value in a list entry is reported under the **last** key only (`value`, `street`), with no
index. Two bad entries give one key, so the reply does not say which entry is wrong.

**`INVALID_INPUT`.** `details` is `{"field", "reason"}`, as in 1.8.0. A body that is empty, malformed,
over 10 MB or not JSON gives `field: "request body"`. Checks that a handler makes itself use this code
too: a day that does not exist, an end before a start.

New codes, not in the 1.8.0 list, all lower case:

- `authorization_pending`, `slow_down`, `access_denied`, `expired_token`: 400, device sign-in (§11).
- `password_login_disabled`: 403, on `/login` and `/password-reset/*` (user_controller.go:106-108).

## 3. Contacts

### 3.1 Contact fields in a write
`POST /contacts` (201 `{"message", "contact"}`) and `PUT /contacts/:id` (200, bare contact) take the
body `ContactInput` (models/dtos.go:24-62). Handlers: contact_controller.go:377 and :623. Changes:

| key | limit | notes |
|---|---|---|
| `note` | 5000 | new. Free text about the contact, not a Note row |
| `pronouns` | 50 | new. Free text. The server trims it |
| `gender` | 50 | now **free text**. The four 1.8.0 values are still the presets. Trimmed |
| `birthday` | | a **new** value must be a day that exists. `--02-29` is valid. A future date is valid |
| `phone`, `phones[].value` | 3 to 20 digits | 1.8.0 needed 5 (middleware/validation.go:154) |
| `anniversary` | | gone. Use a life event (§8) |
| `immich_person_id` | | read only here. A body that holds it does not change it |

- `PUT` still **clears every field that the body leaves out**, except the four job fields. So a PUT
  body without `note` or `pronouns` erases them. A client must start from a fresh GET and send back
  the keys that it does not know.
- `checkContactDates` (:356-375) checks the day only when the value differs from the stored one. An
  old impossible date does not block other edits. The refusal is 400 `INVALID_INPUT`, field
  `birthday`, reason "is not a date that exists".
- The replies of POST, PUT, archive and unarchive hold no associations.

### 3.2 `GET /contacts` (contact_controller.go:464-560)
- `fields=` allows three more names: `pronouns`, `note`, `immich_person_id`. It no longer knows
  `anniversary` and drops it with no error (:293-301).
- `includes=` takes the same five names as 1.8.0. Life events and gifts have **no** include.
- `CreatedAt` and `UpdatedAt` are still `0001-01-01T00:00:00Z` in list items.
- `search=` changed. It now matches the **start of words**, in any order, and ignores case and
  accents (helpers.go:64-93). "ann" no longer finds "Joanna". Digits, and scripts without spaces
  (Chinese, Japanese, Korean, Thai and others), still match anywhere. Only the first 200 characters
  count. The names of unlinked relationships still match anywhere.
- With `search` and no `sort`, the best match is first. 1.8.0 ordered by `id`.

### 3.3 Other contact lists
- `GET /contacts/:id` (:597): the same rules. A full fetch has the five associations, without life
  events and gifts.
- `GET /contacts/circles` (:753): `[]` when there are none, not `null`. It still includes the circles
  of archived contacts and of contacts in the trash.
- `GET /contacts/birthdays` (:580): `birthdays` is never `null`. `photo_thumbnail` is a path (§7).
  The list now leaves out the user's own contact and applies the birthday circle filter (§5.3). An
  ended relationship still counts.

### 3.4 `POST /contacts/bulk-update` (contact_bulk_controller.go:54, models/dtos.go:135-154)
One change to many contacts, all or nothing. New in 2.0.

- Body: `contact_ids` (required, 1 to 1000). At least one of:
  - `add_circles`, `remove_circles`: at most 50 names, each 1 to 100 characters.
  - `how_we_met` (1000), `food_preference` (500), `work_information` (1000), `organization`,
    `department`, `job_title`, `role`, `city` (200 each). `null` or absent leaves the field alone. A
    blank value is refused, so this call cannot clear a field. `city` writes the first address.
  - `archived` (bool). `true` also deletes the reminders of each contact that was not archived.
  - `only_empty` (bool) is an option, not a change: set text only where the contact has none.
- Reply 200: `{"updated": int, "kept": int}`. `kept` counts contacts that kept their own text.
- Errors: 400 `INVALID_INPUT` (field = the blank key, `request` for no change, or `circles` for a
  circle both added and removed). 404 `NOT_FOUND` "Contact not found" when an id is unknown; then
  nothing changes. An id of the caller's that is in the trash is skipped with no error.

## 4. Relationships, activities, notes, reminders and jobs
Jobs did not change, apart from `DeletedAt`. See 1.8.0 §5.4.

### 4.1 Relationships (relationship_controller.go, models/dtos.go:86-94)
Same routes and wrappers as 1.8.0 §4. Two new body keys, `start_date` and `end_date`: `YYYY`,
`YYYY-MM`, `YYYY-MM-DD` or `""`. An empty `end_date` means that the relationship lasts.

- `end_date` must not be before `start_date`, and must not be in the future. The server allows 14
  hours for time zones (employment_history_controller.go:114-146). The refusal is 400
  `INVALID_INPUT`, field `end_date`. `start_date` can be in the future when `end_date` is empty.
- A new `birthday` must be a day that exists, as for a contact.
- `gender` is **not** free text here: `""` or `male female other prefer_not_to_say`.
- `PUT` replaces every field, so a body without the two dates erases them.
- `PUT` and `DELETE` now answer 404 when `:rid` does not belong to contact `:id` (:170, :203). 1.8.0
  did not check `:id`.

### 4.2 Activities (activity_controller.go)
Same routes and wrappers as 1.8.0 §5.2: POST replies `{"message", "activity"}`, PUT replies the bare
activity. Body (:54-62): `title` (1 to 200), `description` (2000), `location` (300), `date`,
`end_date`, `contact_ids` (at most 1000 ids).

- `end_date` is a full RFC 3339 time, not a partial date. The server compares UTC days
  (models/activity.go:25-35). An earlier day than `date` is 400 `INVALID_INPUT`, field `end_date`,
  reason "must not be before date". The same day is stored as `null`. A later day is stored as
  midnight UTC. `""` is refused; send `null`.
- `PUT` without `end_date` erases it. `contact_ids` absent or `null` keeps the contacts.
- With `contact_ids`, a contact in the trash stays linked, but no reply shows it (:320-323).
- An id given twice counts once. 1.8.0 answered 404 for it. An unknown id is still 404 "One or more
  contacts not found", before anything is stored.
- `GET /activities`: `fromDate` also matches an activity whose `end_date` is on or after that day.
  `search` matches the start of words.

### 4.3 Notes (note_controller.go)
Same routes, wrappers, limits and statuses as 1.8.0 §5.1. `PUT` without `contact_id` still detaches
the note. `GET /notes?search=` matches the start of words. A PUT does not change `image`.
`DELETE /notes/:id` removes the image file. A single deleted note does **not** go to the trash.

### 4.4 Reminders (reminder_controller.go:71-79)
Same routes, wrappers and statuses as 1.8.0 §5.3.

- `PUT`: `contact_id` is optional now; absent or `null` keeps the contact. 1.8.0 needed it (its body
  was the `Reminder` model, with `contact_id` required). `by_mail` and `reoccur_from_completion`
  absent or `null` keep their values.
- A monthly, quarterly, half-yearly or yearly reminder keeps the day of the month that it aims for:
  31 January, 28 February, 31 March (services/reminder_service.go:572-582). No key shows this day.
- A yearly reminder on 28 February, with `reoccur_from_completion: false`, aims for the 29th when the
  contact was born on that day (:199-211).

## 5. User

### 5.1 `GET /users/me` (user_settings_controller.go:105-122)
New keys: `hidden_contact_tabs` ([string], never `null`), `self_contact_id` (id or `null`),
`mcp_enabled`, `carddav_hide_deceased` and `demo_mode` (bools). `custom_field_names` is never `null`
now. `enabled_contact_fields` can still be `null`, which means the default set.

### 5.2 Field settings
`PATCH /users/custom-fields`, `/users/enabled-contact-fields`, `/users/contact-field-display`,
`/users/language` and `/users/date-format` keep the bodies, limits and replies of 1.8.0 §6.

- The web app's field list adds `note` and drops `anniversary`. The default set is every key except
  `role` and `work_information`. `pronouns` is not a key of its own
  (`frontend/src/contactFields.ts:5-78`).
- **New:** `PATCH /users/hidden-contact-tabs` (:357-386). Body `{"tabs": [string]}`, required, at most
  20 entries, each `employment_history` or `gifts`. `[]` shows both tabs. Reply
  `{"hidden_contact_tabs": [string]}`, with **no** `message`. A hidden tab keeps its data. There is no
  GET; read `/users/me`.
- **New:** `PUT /users/self-contact`, body `{"contact_id": id}`, marks the contact that is the user.
  `DELETE /users/self-contact` clears the mark. Both reply `{"self_contact_id": id | null}`
  (:438-484). Moving that contact to the trash clears the mark too.

### 5.3 Birthday circle filter (:505-574)
- `GET /users/birthday-circle-filter` → `{"mode": "all" | "include" | "exclude", "circles": [string]}`.
- `PATCH` with the same two keys. `mode` is required. `circles`: at most 200, each at most 100
  characters. The server trims names and drops repeats without regard to case. The reply is the stored
  value. `mode: "all"` stores an empty list. `/users/me` does not hold this setting.
- 400 `INVALID_INPUT`, field `circles`, when `mode` is not `all` and no circle is left.
- It limits `GET /contacts/birthdays`, the birthday email and the webhook. It does not filter the
  birthdays of unlinked relationships (services/birthday_service.go).

### 5.4 `POST /users/change-password` (:578-630)
Same body, checks and order as 1.8.0 §6. The validation key is `new_password`. New: the change ends
every other web session at once. A JWT from before the change answers 401 `TOKEN_INVALID`
(middleware/auth.go:181-199). API tokens keep working.

## 6. Trash (trash_controller.go, services/trash_service.go, models/contact_delete.go)
`DELETE /contacts/:id` has the same route and reply (`{"message": "Contact deleted"}`), but it now
**moves the contact to the trash**. The contact answers 404 everywhere else.

| Request | Reply 200 |
|---|---|
| `GET /trash/contacts` | `{"contacts": [TrashedContact], "retention_days": int}`, newest deletion first, no paging |
| `POST /trash/contacts/:id/restore` | `{"message": "Contact restored"}`. No contact in the reply: fetch it |
| `DELETE /trash/contacts/:id` | `{"message": "Contact deleted for good"}` |
| `DELETE /trash/contacts` | `{"purged": int}`. Empties the whole trash |

`TrashedContact`: `ID`, `firstname`, `lastname`, `nickname`, `deleted_at` (time), `purge_at` (time or
`null`). An id that is not in the trash answers 404 `NOT_FOUND` "Contact not found", with no
`details`.

- **Retention.** `TRASH_RETENTION_DAYS`, default 30 (config/config.go:153). With `0`, nothing is
  purged automatically and `purge_at` is `null`. An hourly job purges expired contacts
  (main.go:155-166), so a contact can stay a little after `purge_at`.
- **Goes to the trash with the contact:** its notes, reminders, relationships, jobs and life events
  (contact_delete.go:48). Its links to activities and gifts, its photo and its completions stay
  stored.
- **A restore brings back** all of these. It does not bring back a note, reminder or other record that
  was deleted on its own more than 2 seconds before the contact (:52-95).
- **A restore does not link again** the relationships of *other* contacts that pointed at this contact
  (:29-37), and does not set the "this is me" mark again.
- **A purge deletes** the records above, the completions, the photo and the note images. It also
  deletes each gift that has no other contact (:121-146). There is no way back.
- Only contacts have a trash. Deleting a note, activity, reminder, relationship, job, life event or
  gift is final for an API client.

## 7. Photo and thumbnail (photo_controller.go)
- `photo_thumbnail` is now `""` or the path
  `/api/v1/contacts/<id>/profile_picture?thumbnail=true&v=<version>` (models/contact.go:65-71). In
  1.8.0 it was a `data:` URL with the picture. The path needs the same `Authorization` header.
  `<version>` changes with the picture. The server ignores `v`. The same path is in
  `GET /contacts/birthdays` and `GET /graph`.
- `GET …/profile_picture?thumbnail=true` (:210-256): a 48×48 JPEG with `ETag` and
  `Cache-Control: private, max-age=31536000, immutable`. 404 "Thumbnail not found" when there is none.
- `GET …/profile_picture`: no change (1.8.0 §5.5).
- `POST …/profile_picture` (:105): same field, limits and errors. The reply is the contact, now with
  `photo_thumbnail`. The server gives an upload 5 minutes; 1.8.0 gave it 15 seconds by default
  (middleware/upload_deadline.go:17). An image of more than 64 megapixels is refused, as in 1.8.0,
  with 400 `VALIDATION_ERROR` "Unsupported or damaged image…" (httputil/image_limit.go:24).
- **New:** `DELETE …/profile_picture` (:174). Reply 200 with the bare contact, `photo: ""` and
  `photo_thumbnail: ""`. A contact with no photo also answers 200. In demo mode: 403 `FORBIDDEN`.

## 8. Life events (life_event_controller.go, models/life_event.go)

| Request | Reply |
|---|---|
| `GET /contacts/:id/life-events` | 200 `{"life_events": [LifeEvent]}` |
| `POST /contacts/:id/life-events` | **201** `{"life_event": LifeEvent}` |
| `PUT /contacts/:id/life-events/:eid` | 200 `{"life_event": LifeEvent}` |
| `DELETE /contacts/:id/life-events/:eid` | 200 `{"message": "Life event deleted"}` |

- `LifeEvent`: `ID`, `contact_id`, `type`, `date`, `note`. **No** `CreatedAt` or `UpdatedAt`.
- Body: `type` (required, 1 to 50 after a trim), `date` (required), `note` (1000). `PUT` replaces all
  three.
- `date` is `YYYY-MM-DD`, or `--MM-DD` for an unknown year. A partial date such as `2020` is refused.
  A day that does not exist is 400 `INVALID_INPUT`, field `date`. On `PUT` the server checks the day
  only when the date changes.
- `type` is free text. The web app offers `Anniversary`, `First met`, `Engagement`, `Wedding`,
  `Child born`, `Graduation`, `New job`, `Moved`, `Retirement` and `Divorce`, stored in English
  (`frontend/src/api/lifeEvents.ts:11-14`).
- Order: `date` descending, then `ID` descending. Events with no year are last.
- **There is no bulk read.** No list or `includes=` has life events, and `/search` does not find them.
  A client needs one request for each contact, or the CSV of §12.

## 9. Gifts (gift_controller.go, models/gift.go)

| Request | Reply 200 |
|---|---|
| `GET /contacts/:id/gifts` | `{"gifts": [Gift]}`, `date` descending, then `ID` descending |
| `POST /gifts` | bare `Gift`. The status is **200, not 201** |
| `GET /gifts/:id` | bare `Gift` |
| `PUT /gifts/:id` | bare `Gift` |
| `DELETE /gifts/:id` | `{"message": "Gift deleted"}`. Final, no trash |

- `Gift`: `ID`, `CreatedAt`, `UpdatedAt`, `title`, `description`, `url`, `status`, `date`, `contacts`
  (always there; entries as in an activity, §2.2).
- Body (:46-54): `title` (required, 1 to 200 after a trim), `description` (2000), `url` (2000),
  `status` (required: `idea`, `given` or `received`), `date` (`""`, `YYYY`, `YYYY-MM` or
  `YYYY-MM-DD`), `contact_ids` (required, 1 to 1000 ids).
- `url` is not checked as a URL. Only the schemes `javascript`, `data`, `vbscript` and `file` are
  refused (middleware/validation.go:165-184).
- `PUT` replaces every field and the contacts. Here `contact_ids` cannot be left out, unlike in an
  activity. A contact in the trash keeps its link.
- There is no `GET /gifts`. All gifts come only through each contact, `/search?type=gifts` or the CSV.

## 10. Images of notes and activities (item_image_controller.go)
One optional image for each note and each activity. `<item>` is `notes` or `activities`.

| Request | Reply 200 |
|---|---|
| `GET /<item>/:id/image` | the JPEG |
| `POST /<item>/:id/image` | `{"image": "<uuid>_image.jpg"}` |
| `DELETE /<item>/:id/image` | `{"image": ""}` |

- The item's `image` key holds the file name, or `""`. The name is new after each upload, so it works
  as a cache key. The list and detail replies give the name, never the picture.
- `POST`: multipart, field `image`. JPEG, PNG or HEIC, at most 10 MB and 64 megapixels. The server
  scales it to at most 1600 pixels on the longer side, keeps the shape and never enlarges it.
- The server ignores EXIF orientation **(inferred: the profile photo uses the same decoder)**.
- An upload or delete moves the item's `UpdatedAt`.
- Errors: 404 "Note not found" or "Activity not found"; 404 "Image not found" on GET and DELETE when
  there is none; 400 `MISSING_FIELD` `image` with no file; 400 `VALIDATION_ERROR` with no `details`
  for a file that is too large or unreadable; 409 `CONFLICT` when another request changed the image;
  403 `FORBIDDEN` for POST and DELETE in demo mode.

## 11. Device sign-in (device_auth_controller.go)
It follows the pattern of RFC 8628. The user approves in a browser where they are signed in, with a
password or with OIDC. The app never sees the password.

1. `POST /device-auth`, no sign-in. Body `{"name": string}`, 1 to 100 characters: the name of the API
   token, shown to the user. Reply 200: `device_code` (secret), `user_code` (`XXXX-XXXX`, consonants),
   `verification_uri`, `verification_uri_complete`, `expires_in` (600), `interval` (5).
2. Show `user_code` and open `verification_uri_complete` (`<base>/device?user_code=…`). `<base>` is
   the server's `FRONTEND_URL`. When that is `*`, it is the origin of the request (:293-305). So it
   can differ from the address that the app uses.
3. `POST /device-auth/token`, no sign-in. Body `{"device_code": string}`. Reply 200:
   `{"id", "name", "created_at", "token"}`. `token` is a normal API token (`meerkat_…`).

Until then the poll answers **400** with one of these codes in the usual envelope:

| code | meaning |
|---|---|
| `authorization_pending` | keep polling |
| `slow_down` | the last poll was less than 5 seconds ago. The interval does not grow |
| `access_denied` | the user refused |
| `expired_token` | expired, already used or unknown. Start again |

- The token is given **once**. If the reply is lost, the token exists but no one holds it. The next
  poll answers `expired_token` (:197-219).
- A user who is not signed in gets Meerkat's sign-in form first. After it, the web app showed the dashboard
  and not the approval page in 3 of 5 tries in the app's browser (2.0.1, iOS 27.2, 2026-12-30). When the
  user opened the address again, the approval page showed.
- 1.8.0 has no such route: `POST /device-auth` answers 404 with the plain text `404 page not found`.
- The browser side is `/device-auth/request`, `/approve` and `/deny`. An API token cannot approve: 403.
- The app's two calls use the rate limit of the sign-in routes (§13).

## 12. Search and export

### 12.1 `GET /search` (search_controller.go)
Params: `q` (required), `type` (`contacts`, `notes`, `activities` or `gifts`; absent = all four),
`page`, `limit` (25, at most 100, for each group). Matching is as in §3.2.

Reply: one key for each group that was asked for, each `{"total": int, "items": [...]}`. **Ids are
`id` here, lower case.** Text is a list of segments, `[{"text": string, "match": bool}]`, or `null`.

- `contacts`: `id`, `name` (segments), `detail` (segments), `detail_field`, `detail_name`,
  `archived`. Searches every text field, circles, custom fields and unlinked relationships. Archived
  contacts are included, last. `detail` is `null` when the name matched.
- `notes`: `id`, `contact_id` (nullable), `contact_name`, `date`, `snippet`. Notes with and without a
  contact.
- `activities`: `id`, `title`, `date`, `end_date` (absent when none), `snippet`, `contacts` (names).
- `gifts`: `id`, `title`, `status`, `date`, `snippet`, `contacts` (`[{"id", "name"}]`).

Errors: 400 `VALIDATION_ERROR` when `q` is missing or empty, or `type` is unknown. 400
`INVALID_INPUT`, field `q`, when `q` is only spaces.

### 12.2 `GET /export` (export_controller.go:53)
One CSV file with sections, each after a line such as `=== CONTACTS ===`. Order: CONTACTS,
RELATIONSHIPS, ACTIVITIES, NOTES, **LIFE EVENTS**, **EMPLOYMENT HISTORY**, **GIFTS**, REMINDERS. The
three in bold are new.

- CONTACTS: added `Pronouns` and `Note`, removed `Anniversary` (models/import.go:185-193). These
  columns are in the middle, so read columns **by name**, not by position.
- RELATIONSHIPS adds `Start Date` and `End Date`. ACTIVITIES adds `Contact IDs` and `End Date`.
  REMINDERS adds `Email Sent` and `Anchor Day`. All are at the end of their section.
- LIFE EVENTS: `ID, Contact ID, Contact Name, Type, Date, Note`.
- GIFTS: `ID, Title, Description, URL, Status, Date, Contact Names, Contact IDs, Created At,
  Updated At`. Ids are separated by `; `. A gift whose contacts are all in the trash is left out.
- Contacts in the trash, completions, photos and images are not in the file.

## 13. Sign-in, limits and transport
- `GET /auth/config` (oidc_controller.go:37-66), no sign-in and no rate limit: `oidc_enabled`,
  `oidc_provider_name` (absent when off), `password_login_enabled`, `registration_enabled`,
  `demo_mode` (absent when false). `/auth/oidc/config` still works.
- `POST /login`: same body and reply. An OIDC-only server answers 403 `password_login_disabled`. The
  lock after 5 failures now counts for each account **and client address** (middleware/rate_limiter.go:51-59).
- `POST /api-tokens` with an API token is 403 `FORBIDDEN` (api_token_controller.go:93-96). 1.8.0
  allowed it. A session JWT still works, as a cookie or as `Bearer`.
- **Rate limits** have the numbers of 1.8.0 §7: API routes 100 a minute with a burst of 500, sign-in
  routes 120 a minute with a burst of 50, for each client address. 429 still has no `Retry-After`.
  Only `/proxy/image` has a new limit of its own.
- **The image has no nginx now.** The Go server answers directly. Two effects:
  - Meerkat does **not compress** API replies. A reverse proxy in front still can (routes/static.go:48).
  - The client address is the TCP peer unless `TRUSTED_PROXIES` is set. Behind a reverse proxy, all
    clients then share one bucket and one lock.
- Also new: `/immich/*`, `/contacts/:id/immich-person`, `/ics-feed`, `/mcp`, `/users/mcp`,
  `/users/carddav-deceased`, `/import`, `/admin/backups`.

## 14. What the upgrade does to old data (database/migrations/)
- **Anniversary (000057).** Each contact with an `anniversary` gets a life event of type
  `Anniversary` with the same date and an empty note. Then the column is dropped. The contact's
  `UpdatedAt` does not change. A contact in the trash gets its event too, and a restore brings it back.
- **`enabled_contact_fields` (000034).** A saved, non-empty list gets `note` at the end. `null` and
  `[]` stay as they are. The old `anniversary` entry **stays in the list**, so a client must ignore
  names that it does not know.
- **Contact note and pronouns (000034, 000045).** Text that came over CardDAV or a vCard import, and
  that 1.8.0 kept hidden, moves into `note` (cut to 5000) and `pronouns` (cut to 50).
- **Thumbnails (000040, services/thumbnail_export.go:25).** At the first start, the stored thumbnails
  become files. If that fails, `photo_thumbnail` is `""`, but `?thumbnail=true` still serves the old
  picture. `photo` does not change.
- **Contacts deleted before the upgrade (000047, 000060).** They show up in the trash, without their
  photos. Their retention counts from the upgrade. A restore does not bring back their activity links,
  which 1.8.0 deleted.
