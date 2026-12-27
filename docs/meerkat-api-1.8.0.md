# Meerkat CRM 1.8.0 REST API: read-only reference for Moor Cat

Source: tag `v1.8.0` (commit `19edfd8a8bcb8f0754cf0ed234af46176be78989`, 2026-11-10), `backend/`.
All file:line references are relative to `backend/`. Everything here was read from the source unless
marked **(inferred)**. Nothing was built or run.

Routes: `routes/routes.go`. Base path `/api/v1`. All endpoints below except auth/config/health sit
in the `protected` group: `APIRateLimitMiddleware` then `AuthMiddleware` (routes.go:47-49).

---

## 0. Serialization conventions (read first)

- **`gorm.Model` fields have no json tags**, so every model row serializes these exact keys:
  `"ID"` (uint), `"CreatedAt"` (time), `"UpdatedAt"` (time), `"DeletedAt"` (`gorm.DeletedAt`:
  `null` or time). Soft-deleted rows are excluded by GORM, so `DeletedAt` is always `null` in
  practice **(inferred from GORM default scope)**. The web frontend's TS types confirm `ID`,
  `CreatedAt`, `UpdatedAt` (frontend/src/api/relationships.ts:5-8).
  DTO types that are *not* gorm models use lowercase `id`, `created_at` (e.g. `/users/me`).
- **Times** (`time.Time`) use Go's default JSON encoding: RFC 3339 with optional fractional
  seconds and a zone offset (e.g. `2026-11-10T08:32:40.123456+05:30` or `...Z`). Parse with a
  formatter that accepts both with and without fractional seconds.
- **Zero values are not omitted.** Most string fields have no `omitempty`: empty means `""`.
  Slices/maps with no data may be `null` (Go nil) rather than `[]`/`{}`; decode as optionals.
- **Struct-typed `omitempty` does not omit.** `Note.Contact` and `Reminder.Contact` are
  `Contact` (not pointer) with `json:"contact,omitempty"`; Go never omits structs, so every note
  and reminder carries a full zero-valued `contact` object (`"ID":0`, `"firstname":""`, …,
  `"CreatedAt":"0001-01-01T00:00:00Z"`). Ignore it.
- **Partial selects leave zero values, not absent keys.** Where the server `Select`s a few
  columns (contact list, `related_contact`, activity `contacts`, …), all other Contact keys are
  still present with zero values. You cannot distinguish "empty" from "not fetched".
- **Unknown routes**: no `NoRoute` handler is registered, so gin's default plain-text
  `404 page not found` applies **(inferred from gin default)**.
- **Compression**: the backend (`gin.Default()`, main.go:98) does not gzip. In the official
  all-in-one image, nginx in front does `gzip on` for `application/json`
  (docker/nginx.conf). Behind SWAG it depends on SWAG's config.

### The Contact object (models/contact.go:47-114)

Json tags verbatim. Type → Swift-ish nullability.

| key | Go type | notes |
|---|---|---|
| `ID`, `CreatedAt`, `UpdatedAt`, `DeletedAt` | gorm.Model | see above |
| `firstname` | string | required on write |
| `lastname` | string | |
| `nickname` | string | |
| `gender` | string | `""` or one of `male female other prefer_not_to_say` (validated on API writes) |
| `email` | string | denormalized = `emails[0].value` (BeforeSave, :129-140) |
| `phone` | string | denormalized = `phones[0].value` |
| `birthday` | string | see Dates below |
| `photo` | string | server filename of full photo, `"<uuid>_photo.jpg"` or `""` |
| `relationships` | []Relationship | **no omitempty** → `null` unless preloaded |
| `address` | string | denormalized one-line `addresses[0]` (`FormatAddress`, :117) |
| `how_we_met` | string | |
| `food_preference` | string | |
| `work_information` | string | |
| `contact_information` | string | |
| `circles` | []string | may be `null` |
| `activities` | []Activity | `omitempty` (absent when empty/nil) |
| `notes` | []Note | `omitempty` |
| `reminders` | []Reminder | `omitempty` |
| `employment_histories` | []EmploymentHistory | `omitempty` (note the plural key) |
| `emails` | [{`type`,`value`}] | may be `null` |
| `phones` | [{`type`,`value`}] | may be `null` |
| `addresses` | [{`type`,`street`,`city`,`region`,`postal`,`country`}] | may be `null` |
| `urls` | [{`type`,`value`}] | may be `null` |
| `impps` | [{`type`,`value`}] | `type` = service e.g. `telegram` |
| `prefix`, `middle_name`, `suffix` | string | vCard N parts |
| `organization`, `department`, `job_title`, `role` | string | mirror the current (open) employment entry |
| `anniversary` | string | same format as birthday |
| `is_deceased` | bool | |
| `deceased_date` | string | full `YYYY-MM-DD` only |
| `custom_fields` | map[string]string | may be `null`; keys are names from `/users/custom-fields` **(inferred)** |
| `archived` | bool | |

Not serialized (`json:"-"`): `UserID`, `PhotoThumbnail`, `VCardUID`, `VCardExtra`, `ETag`,
`RevertStaleEmployment`. The thumbnail is exposed only via the `ContactResponse` wrapper (list
endpoints) as `photo_thumbnail`.

`ContactResponse` (models/dtos.go:239-242) = all Contact keys flattened (embedded struct) plus
`"photo_thumbnail": string` — a `data:image/jpeg;base64,...` URL of a 48×48 JPEG, or `""`.

### Dates

- `birthday`, `anniversary` (contact and relationship): validator `birthday`
  (middleware/validation.go:171-180) accepts `""`, `YYYY-MM-DD`, or **`--MM-DD` for unknown
  year**. Shape only: an impossible date like `2023-02-30` passes.
- CardDAV writes go through `normalizeBirthday` (carddav/vcard_mapper.go:936-958): converts
  `YYYYMMDD` and `--MMDD`, but **returns any other input unchanged**, so a CardDAV client can
  store a non-conforming string. Parse defensively; treat unparseable as "unknown".
- The birthday service reads month/day from the *last 5 characters* of the string
  (services/birthday_service.go:149-158), which works for both shapes.
- `deceased_date`: full `YYYY-MM-DD`, not in the future, not before a known-year birthday.
- Employment `start_date`/`end_date`: `partialdate` = `YYYY`, `YYYY-MM`, or `YYYY-MM-DD`
  (validation.go:220-221). Empty `end_date` = current job.
- Notes `date`, activities `date`, reminders `remind_at`, completions `completed_at`: full
  `time.Time` (RFC 3339).
- The user's display preference is `date_format` ∈ `eu us iso` (`/users/me`).

---

## 1. Auth

### 1.1 `AuthMiddleware` (middleware/auth.go:20-133)

Order of credential lookup:
1. **Cookie `auth_token`** if present and non-empty — takes precedence; header is then ignored.
2. Else `Authorization` header; must start with `Bearer ` (else 401 `UNAUTHORIZED`
   "Authorization header must start with Bearer"). Missing → 401 `UNAUTHORIZED`
   "Authorization token required".

Token kinds:
- **API token** — string starts with `meerkat_`. SHA-256 hex looked up in `api_tokens` where
  `revoked_at IS NULL` (:47-67). No expiry, no scopes: full access to every non-admin route,
  reads and writes. Admin routes reject API tokens (middleware/admin.go:28). `last_used_at`
  updated asynchronously. Format: `meerkat_` + base64url(32 random bytes), no padding
  (controllers/api_token_controller.go:62-68). Unknown/revoked → 401 `TOKEN_INVALID`.
- **JWT** — anything else. HS256 with server `JWT_SECRET_KEY`. Claims: `authorized`,
  `username`, `user_id`, `auth_time`, `exp` (:218-224). Expired → 401 `TOKEN_EXPIRED`; any
  other failure → 401 `TOKEN_INVALID`. A JWT works as `Bearer` too, not only as a cookie.
- Both kinds then require the user row to still exist (`requireExistingUser`, :137-150): missing
  user → 401 `TOKEN_INVALID`; DB error → 500 `INTERNAL_ERROR`.

Sliding refresh (`refreshCookie`, :154-194) happens **only when the JWT came from the cookie**:
once less than half the lifetime remains, the response carries a new `Set-Cookie: auth_token`,
with expiry capped at `auth_time + JWT_MAX_SESSION_HOURS`. Not renewed if the password changed
after `auth_time`. A JWT sent as `Bearer` is never refreshed.

Config defaults (config/config.go:67-80): `JWT_EXPIRY_HOURS` = 96; `JWT_MAX_SESSION_HOURS` =
max(720, expiry). Valid range 1–8760.

Pitfall for the app: because the cookie wins, if `URLSession`'s cookie store ever holds an
`auth_token` (e.g. after calling `/login`), a stale cookie overrides a valid Bearer API token
and yields 401. Use a session without cookie storage when authenticating with an API token
**(inferred, iOS side)**.

### 1.2 `POST /api/v1/login` (controllers/user_controller.go:94-193)

- Rate limit: `AuthRateLimitMiddleware` (see §7). No auth.
- Body (`LoginInput`, :87-91): `{"identifier": string, "email": string (legacy), "password": string}`.
  `identifier` is username or email (contains `@` → email), lower-cased before lookup.
- Success 200: body is **only** `{"language": string, "date_format": string}`. The JWT is sent
  solely as `Set-Cookie: auth_token=<jwt>; Path=/; Max-Age=<JWT_EXPIRY_HOURS*3600>; HttpOnly;
  SameSite=Lax` (+ `Secure` if `COOKIE_SECURE`, `Domain` if `COOKIE_DOMAIN`) (:172-182).
  **No token in the JSON body, no refresh token, no refresh endpoint.**
- Errors: 400 `INVALID_INPUT` (bad JSON) / `MISSING_FIELD` (`identifier` or `password`);
  401 `INVALID_CREDENTIALS`; 429 `RATE_LIMIT_EXCEEDED` with `details.retry_after` (seconds,
  int) and `details.retry_after_at` (RFC 3339) when the account is locked (:80-85).
- Per-identifier lockout (middleware/rate_limiter.go:14-24, 70-104): from the 5th failure,
  locked for 1 min × 2^(failures−5), capped at 30 min; memory forgotten 1 h after last
  failure; cleared on success. Also counts unknown identifiers.
- A native app *can* read `Set-Cookie` from `HTTPURLResponse` (HttpOnly only hides it from JS)
  and then send the JWT as `Bearer` **(inferred, iOS side)** — but it would expire after 96 h
  by default with no renewal unless sent as a cookie.

### 1.3 `POST /api/v1/logout` (user_controller.go:196-209)

Clears the cookie (`Max-Age=-1`). Returns `{"message":"Logged out successfully"}`. Stateless:
the JWT itself stays valid until `exp`. No auth required.

### 1.4 OIDC

- `GET /api/v1/auth/oidc/config` (controllers/oidc_controller.go:18-26) — always registered,
  public, no rate limiter attached. Returns
  `{"enabled": bool}` plus `"provider_name": string` (the provider URL's host, or `"SSO"`)
  when enabled. **There is no `/auth/config` route**; this is the one.
- `GET /api/v1/auth/oidc/login` (oidc_controller.go:29-48) — only registered when OIDC is
  configured (`OIDC_PROVIDER_URL`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET` all set). Sets
  HttpOnly cookies `oidc_state` and `oidc_nonce` (10 min, path `/api/v1/auth/oidc/callback`)
  and 302-redirects to the provider. Scopes `openid email profile`
  (services/oidc_service.go:41). **No PKCE** (plain `AuthCodeURL(state, nonce)`, :63-65).
  Takes no query parameters: no way to pass a client redirect URI or app state.
- `GET /api/v1/auth/oidc/callback` (oidc_controller.go:51-145) — confidential-client code
  exchange using the server's client secret. Redirect URI is fixed:
  `FRONTEND_URL + "/api/v1/auth/oidc/callback"` (config.go:144), "not configurable".
  On success: sets the `auth_token` cookie and **302 to `/`** (the web app). On failure: 302 to
  `/login?error=oidc_denied|oidc_error|oidc_no_account`. Never returns a token in a URL or body.
- Native-app use: no custom-scheme redirect, no token hand-off, no PKCE. The only path would be
  running the whole flow in a web view and lifting the HttpOnly `auth_token` cookie out of the
  web view's cookie store (`WKHTTPCookieStore` exposes HttpOnly cookies to native code), then
  minting an API token with it via `POST /api/v1/api-tokens` **(inferred; not tested)**.
  `ASWebAuthenticationSession` cannot work as-is, because the flow ends at `https://<host>/`,
  not at an app callback, and its cookie jar is not readable by the app **(inferred)**.

### 1.5 Practical auth options for Moor Cat (summary)

1. **Pasted API token** (`meerkat_…`, created in Meerkat settings): Bearer, never expires,
   revocable, works with password and OIDC accounts. Simplest and fully supported.
2. **Username/password → JWT cookie → mint API token**: `POST /login`, capture `auth_token`
   from `Set-Cookie`, call `POST /api-tokens {"name": "..."}` with it (response field `token`,
   models/dtos.go:331-334), store that token, discard the JWT. Uses a write endpoint; lockout
   rules apply.
3. OIDC: only via a web-view cookie scrape (above). Fragile.

---

## 2. Server version / health

- `GET /health` (controllers/health_controller.go:27-50), outside `/api/v1`, no auth, no rate
  limit. Returns `{"status": "healthy"|"unhealthy", "timestamp": RFC3339 UTC,
  "database": {"status": string, "response_time_ms": number}, "version": "0.1.0"}`. 503 when
  DB is unhealthy. **`version` is hard-coded `"0.1.0"`** — useless for detection.
- No version anywhere else: no ldflags in either Dockerfile, no version header, frontend
  `package.json` is also `0.1.0`. Response headers set by the backend: `X-Request-ID`,
  `X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy`, HSTS when `COOKIE_SECURE`.
- Probed 2026-12-02 against a 1.8.0 server: `/health` returned `"version":"0.1.0"`, and
  `/api/v1/auth/config` returned 404 (that route exists only after 1.8.0).
- **No way to detect the Meerkat version from the API.** Keys tell releases apart: no
  `enabled_contact_fields` key on `/users/me` means older than 1.5.0; no `is_deceased` key on a
  contact means older than 1.8.0. Before 1.8.0, `GET /contacts` drops `fields=` and `includes=`
  names it doesn't know. Checked on live 1.7.0 and 1.4.1 servers, 2026-12-08.
- Moor Cat supports 1.8.0 and later (ADR-0012). It refuses a server whose `/users/me` reply has
  no `hide_empty_contact_fields` key (§6): 1.8.0 always sends it, and 1.7.0's backend does not
  have it (read from the source; not probed on 1.7.0).

---

## 3. Contacts

### 3.1 `GET /api/v1/contacts` — controllers/contact_controller.go:128-238

Query params:
| param | default | behaviour |
|---|---|---|
| `page` | 1 | positive int, else default (helpers.go:73-93) |
| `limit` | 25 | positive int, **capped at 100** |
| `sort` | `id` | one of `firstname lastname id random`; anything else → `id` |
| `order` | `desc` | `asc`/`desc`; anything else → `desc` |
| `search` | — | substring (SQL `LIKE %term%`, wildcards escaped; ASCII case-insensitive in SQLite **(inferred)**) over `firstname`, `lastname`, `nickname`, `firstname+' '+lastname`, `nickname+' '+lastname`, `email`, `phone`, every `emails[].value`, every `phones[].value`, and **the `name` of unlinked relationships** of the contact (:113-126) — so searching a child's name finds the parent |
| `circle` | — | exact match on one circle name |
| `archived` | — | `true` → only archived; otherwise only non-archived |
| `include_archived` | — | `true` → both (overrides `archived`); with `search`, non-archived sort first |
| `fields` | all allowed | comma list; each must be in `contactSelectableFields` (:26-34), **case-sensitive** — the id is `ID`, not `id`; invalid names silently dropped |
| `includes` | — | comma list of `notes`, `activities`, `relationships`, `reminders`, `employment_history` → preloads (keys in output: `notes`, `activities`, `relationships`, `reminders`, `employment_histories`) |

Allowed `fields`: `ID firstname lastname nickname gender email phone birthday address how_we_met
food_preference work_information contact_information circles photo photo_thumbnail
custom_fields archived emails phones addresses urls impps prefix middle_name suffix
organization department job_title role anniversary is_deceased deceased_date`.

Response 200:
```
{ "contacts": [ContactResponse], "total": int64, "page": int, "limit": int }
```
- No `total_pages`, no next link. `total` is the filtered count.
- **`CreatedAt`/`UpdatedAt` are not in the select list**, so in list results they are the zero
  time `0001-01-01T00:00:00Z`. Quirk: if `fields` is given but contains *only* invalid names,
  no `Select` is applied and all columns (including real `CreatedAt`/`UpdatedAt`) are returned
  (:139-149, :199-201). Unintended behaviour; don't build on it without a test.
- `relationships` is `null` unless `includes=relationships`. Preloaded relationships do *not*
  include `related_contact`, only `related_contact_id`.
- `sort=random` + pagination gives non-repeatable pages.

### 3.2 `GET /api/v1/contacts/:id` — contact_controller.go:300-343

- Param `fields` (same allow-list). If given: only those columns, **no associations**.
- If absent: all columns plus preloads of `notes`, `activities`, `relationships`, `reminders`,
  `employment_histories` (:329-331).
- Returns a bare **Contact** (not ContactResponse): **no `photo_thumbnail` key**.
- Preloaded `relationships` have no `related_contact` object; preloaded `activities` have no
  `contacts`; each preloaded note/reminder carries the zero-valued `contact` object.
- Archived contacts are returned normally.
- 404 `NOT_FOUND` "Contact not found", `details.id`.
- Real `CreatedAt`/`UpdatedAt` here (full fetch).

### 3.3 `GET /api/v1/contacts/circles` — contact_controller.go:467-487

Bare JSON array of strings (not wrapped): distinct circle names. Raw SQL with no
`deleted_at`/`archived` filter, so it **includes circles of archived and soft-deleted
contacts**. Unordered. `null` when there are none (probed 2026-12-09 on 1.8.0 with an account that has no
contacts). The app does not call this endpoint.

### 3.4 `GET /api/v1/contacts/birthdays` — contact_controller.go:281-298, services/birthday_service.go:14-145

`{"birthdays": [Birthday] | null}`. `Birthday` (models/dtos.go:245-253):
`type` ("contact"|"relationship"), `name`, `birthday` (raw stored string), `photo_thumbnail`
(omitempty; for relationships it is the *parent's* thumbnail), `contact_id` (the person, or the
parent contact for relationships), `relationship_type` (omitempty), `associated_contact_name`
(omitempty).
- Window: rest of the current month (day ≥ today) plus the whole next month, by server clock
  and timezone. Excludes archived and deceased contacts.
- Relationship birthdays are included **only for unlinked relationships**
  (`related_contact_id IS NULL`) whose parent contact is not archived/deceased.
- Display name: `nickname` (else `firstname`) + `" " + lastname`.
- Sorted by days until birthday; truncated to 5 unless more fall within 14 days.
- No query params.

### 3.5 `GET /api/v1/contacts/random` — contact_controller.go:240-279

`{"contacts": [ContactResponse]}`: 5 random non-archived contacts, columns `ID firstname
lastname nickname circles photo_thumbnail` only (rest zero-valued). No params.

Write endpoints (for later): `POST /contacts`, `PUT /contacts/:id` (full replace semantics
except employment scalars), `DELETE /contacts/:id` (soft-delete cascade), `POST
/contacts/:id/archive` (also deletes its reminders), `POST /contacts/:id/unarchive`.

---

## 4. Relationships (the important part)

### 4.1 Model (models/relationship.go:7-18)

| key | Go type | notes |
|---|---|---|
| `ID`, `CreatedAt`, `UpdatedAt`, `DeletedAt` | gorm.Model | |
| `name` | string | **required**, 1–100. "Name of the related person" |
| `type` | string | **required**, 1–50, free text. Web UI presets: `Child Parent Mother Father Spouse Partner Sibling Brother Sister Friend Best Friend Colleague Manager Employee Neighbor Other`, or any custom string (frontend/src/api/relationships.ts:116-133) |
| `gender` | string | `""` or `male female other prefer_not_to_say` |
| `birthday` | string | same format as contact birthday, incl. `--MM-DD` |
| `contact_id` | uint | the owning contact ("this person has a …") |
| `related_contact_id` | *uint | **nullable**; link to another contact |
| `related_contact` | *Contact | `omitempty`; present only where preloaded |
| `source_contact` | *Contact | `omitempty`; present only on incoming endpoint |

**Yes, a relationship can describe a person with no contact record.** `related_contact_id`
is optional; `name`, `gender`, `birthday` live on the relationship row itself. This is a
first-class path: search matches unlinked relationship names (contact_controller.go:121-123),
and the birthdays endpoint lists unlinked relationship birthdays.

Direction: one-directional rows. `type` describes the *related person relative to the owning
contact* (a row on Alice with `type:"Child", name:"Bob"` = Bob is Alice's child) **(inferred
from model comments and UI)**. The server creates **no reciprocal row**; the reverse view is
`/incoming-relationships`, whose `type` is still from the source contact's perspective
(Carol's incoming row `type:"Spouse"` from Dave means "Carol is Dave's spouse").

When linked, `name`/`gender`/`birthday` are still stored on the row and **are not kept in sync
with the linked contact**. The web UI prefers the linked contact's data:
`displayName = linked ? contactDisplayName(related_contact) : name`,
`gender = related_contact.gender || gender`, `birthday = related_contact.birthday || birthday`
(frontend/src/components/RelationshipList.tsx:84-89). Do the same.

When a linked contact is deleted, every relationship pointing at it gets
`related_contact_id = NULL` and keeps its own name/type (models/contact_delete.go:17-23); it
silently becomes an unlinked relationship. When the owning contact is deleted, its own
relationships are soft-deleted. Archiving changes nothing on relationships.

### 4.2 `GET /api/v1/contacts/:id/relationships` — controllers/relationship_controller.go:16-42

- 404 if the contact isn't the caller's.
- Response: `{"relationships": [Relationship]}` (`[]` when none **(inferred: GORM Find on empty)**).
- `related_contact` preloaded with columns `ID, Firstname, Lastname, Gender, Birthday` only
  (:33-35); every other Contact key present with zero values (`"relationships": null`,
  `"CreatedAt":"0001-01-01T00:00:00Z"`, …). Archived related contacts are included.
  `related_contact` absent when unlinked. No `photo_thumbnail` for the related person — fetch
  it from the contact list or `/profile_picture?thumbnail=true`.
- No ordering clause (DB order, likely id ascending **(inferred)**). No params.

### 4.3 `GET /api/v1/contacts/:id/incoming-relationships` — relationship_controller.go:45-69

- Rows where `related_contact_id = :id`.
- Response: `{"incoming_relationships": [Relationship]}` with `source_contact` preloaded
  (`ID, Firstname, Lastname` only; others zero). `related_contact` absent.
- No params, no ordering.

Write endpoints: `POST /contacts/:id/relationships` (201 `{"relationship": …}`),
`PUT /contacts/:id/relationships/:rid` (returns bare relationship), `DELETE
/contacts/:id/relationships/:rid`. Body `RelationshipInput` (dtos.go:216-222): `name`, `type`,
`gender`, `birthday`, `related_contact_id`.

### 4.4 Bulk loading

For an offline graph: `GET /contacts?includes=relationships&limit=100&include_archived=true`
pages through every contact with its outgoing relationship rows (with `related_contact_id`, no
`related_contact`). Incoming edges are derivable locally from those rows.

---

## 5. Other per-contact and global resources

### 5.1 Notes (models/note.go:10-17)

Note keys: gorm.Model keys, `content` (string ≤5000), `date` (time), `contact_id` (*uint,
`null` for unassigned notes), `contact` (always present, zero Contact — ignore).

- `GET /api/v1/contacts/:id/notes` — controllers/note_controller.go:257-288.
  `{"notes": [Note]}` (`[]` when none; probed, see §9). No pagination,
  no explicit order. 404 if contact not owned.
- `GET /api/v1/notes` — note_controller.go:122-179. **Only unassigned notes**
  (`contact_id IS NULL`), journal-style. Params: `page`, `limit` (25/100), `search` (content
  substring), `fromDate`, `toDate` (`YYYY-MM-DD`; `toDate` inclusive; unparseable ignored).
  Ordered `date DESC, id DESC`. Response `{"notes", "total", "page", "limit"}`.
- `GET /api/v1/notes/:id` — note_controller.go:105-120. Bare Note (assigned or not).
- Writes: `POST /contacts/:id/notes`, `POST /notes`, `PUT /notes/:id`, `DELETE /notes/:id`.

### 5.2 Activities (models/activity.go:10-18)

Activity keys: gorm.Model keys, `title`, `description`, `location`, `date` (time), `contacts`
([]Contact, `omitempty`). Preloaded contacts select `ID, Firstname, Lastname, PhotoThumbnail,
Circles` — but `PhotoThumbnail` is `json:"-"` on Contact, so **no thumbnail is serialized**;
keys present: zero-valued Contact plus real `ID`, `firstname`, `lastname`, `circles`.
Archived participants are included.

- `GET /api/v1/contacts/:id/activities` — controllers/activity_controller.go:276-311.
  `{"activities": [Activity]}` with `contacts`. No pagination, no explicit order.
- `GET /api/v1/activities` — activity_controller.go:99-179. Params: `page`, `limit`,
  `include=contacts` (exact value) to preload participants, `search` (title, description,
  location, participant first/last/nickname), `fromDate`, `toDate` (as notes). Ordered
  `date DESC, id DESC`. `{"activities", "total", "page", "limit"}`.
- `GET /api/v1/activities/:id` — activity_controller.go:75-97. Bare Activity with `contacts`.
- Writes: `POST /activities` (`ActivityInput`: `title`, `description`, `location`, `date`,
  `contact_ids`), `PUT /activities/:id`, `DELETE /activities/:id`. The same from 1.5.0 to 1.8.0
  (measured with live-check on 1.5.0, 1.7.0 and 1.8.0, 2026-12-11):
  - POST answers 404 "One or more contacts" for an unknown `contact_ids` entry, before it stores
    anything. Its reply is wrapped, `{"message", "activity"}`, with `contacts`. 1.8.0 inserts the
    activity and its participants in one transaction; 1.5.0 to 1.7.x do not.
  - PUT sets all four text and date fields from the body, so a blank `location` clears it. Without
    `contact_ids` (absent or null) the participants are kept; with it, even `[]`, they are
    replaced. Its reply is the **bare** Activity with `contacts`, not wrapped. 1.5.0 to 1.7.x
    save the associations too; a participant's `UpdatedAt` did not move across a title PUT.
  - DELETE answers `{"message": "Activity deleted"}`, then GET answers 404.

### 5.3 Reminders (models/reminder.go:9-31)

Reminder keys: gorm.Model keys, `message`, `by_mail` (*bool), `remind_at` (time), `recurrence`
(`once weekly monthly quarterly six-months yearly`), `reoccur_from_completion` (*bool),
`completed` (bool), `email_sent` (bool), `last_sent` (*time, nullable), `contact_id` (*uint;
DB `not null`), `contact` (always zero Contact; not preloaded anywhere — ignore).

`completed` is effectively always `false` on stored rows: completing a `once` reminder deletes
it; completing a recurring one resets it and moves `remind_at` (reminder_controller.go:265-345)
**(inferred from that handler being the only writer of `Completed = true`)**.

- `GET /api/v1/reminders` — reminder_controller.go:198-218. `{"reminders": [Reminder]}`,
  all of the user's reminders, `remind_at ASC`, no pagination, no params.
- `GET /api/v1/reminders/upcoming` — :221-262. Not-completed reminders with
  `remind_at <= now+7d` (**includes overdue**), `remind_at ASC`; if that set has ≤5, returns
  instead the next 5 not-completed reminders overall. `{"reminders": [...]}`.
- `GET /api/v1/contacts/:id/reminders` — :177-195. `{"reminders": [...]}` via Preload
  (`[]` when none; probed, see §9), no order.
- `GET /api/v1/reminders/:id` — :67-82. Bare Reminder.
- `GET /api/v1/contacts/:id/reminder-completions` — :348-373. `{"completions":
  [ReminderCompletion]}`, `completed_at DESC`. ReminderCompletion keys: gorm.Model keys,
  `reminder_id` (*uint, `omitempty`), `contact_id` (uint), `message`, `completed_at` (time).
- Writes: `POST /contacts/:id/reminders`, `PUT /reminders/:id`, `POST /reminders/:id/complete`
  (`?skip=true` skips the completion record), `DELETE /reminders/:id`,
  `DELETE /reminder-completions/:id`.

### 5.4 Employment history (models/employment_history.go:15-27)

Keys: gorm.Model keys, `contact_id`, `organization`, `department`, `job_title`, `role`,
`start_date`, `end_date` (partial dates; `""` end = current), `notes`.

- `GET /api/v1/contacts/:id/employment-history` — controllers/employment_history_controller.go:32-57.
  `{"employment_history": [EmploymentHistory]}`. Sorted (services/employment_history_service.go:50-67):
  open entries first (latest start first), then closed by latest end; undated last.
  With two open entries, the contact's Organization and other Work fields come from the first
  one, the latest start (probed 2026-12-09 on the dev server; the later-start job was created first).
- Writes: `POST`, `PUT /:eid`, `DELETE /:eid`, `POST /:eid/end`.

### 5.5 Profile picture

`GET /api/v1/contacts/:id/profile_picture` — controllers/photo_controller.go:31-110.
- `?thumbnail=true`: decodes the stored base64 thumbnail and returns raw bytes,
  `Content-Type: image/jpeg`, 48×48 JPEG q85. No caching headers. 404 `NOT_FOUND`
  ("Thumbnail not found") if none or legacy file-based.
- Otherwise: full photo via `c.File` (Go `http.ServeFile`): JPEG, square (centre-cropped),
  max 400×400 (only downscaled), q85 (:277-300). `Content-Type` from extension (`.jpg` →
  `image/jpeg`). `http.ServeFile` sends `Last-Modified`, honours `If-Modified-Since`
  (304) and `Range`; **no `ETag`, no `Cache-Control`** **(inferred from net/http behaviour)**.
  404 "Photo not found" / "Image not found".
- Cache key: the contact's `photo` field is a fresh `<uuid>_photo.jpg` on every upload
  (photo_controller.go:277-278, carddav/vcard_mapper.go:562), so `photo` changing ⇔ picture
  changed. `photo == ""` → no picture (skip the request).
- Thumbnails also arrive inline as `photo_thumbnail` in list responses.
- Write: `POST /contacts/:id/profile_picture` (multipart; disabled in demo mode). File field
  `photo`; JPEG, PNG or HEIC, at most 10 MB. Centre-crops, scales to ≤400×400, saves a new
  `<uuid>_photo.jpg` and a 48×48 thumbnail, deletes the old file. 200: the bare contact, whose
  `photo` is the new name; the thumbnail is `json:"-"`, not in the reply. A bad picture is 400
  `VALIDATION_ERROR` ("Unsupported or damaged image…", "File too large…"); no `photo` part is
  200 with the contact unchanged. EXIF orientation is ignored (Go's decoders), so Moor Cat
  uploads upright pixels (#83). No delete endpoint before `main` (2026-12-09).

### 5.6 `GET /api/v1/proxy/image?url=…` — photo_controller.go:356-373, httputil/fetch.go:146-262

Server-side fetch of an external http/https image (SSRF-guarded: private IPs refused, ≤3
redirects, 15 s timeout, upstream must return 200 with `Content-Type: image/*`, ≤10 MB).
Returns the bytes with upstream content type. Error 503 `EXTERNAL_SERVICE_ERROR`; 400
`MISSING_FIELD` without `url`. Exists for the web UI's CORS problem; a native app has no use for it.

### 5.7 `GET /api/v1/graph` — controllers/graph_controller.go:15-116

`{"nodes": [GraphNode], "edges": [GraphEdge]}` (models/dtos.go:256-277).
- GraphNode: `id` (`"c-<contactID>"` or `"a-<activityID>"`), `type` (`contact`|`activity`),
  `label` (`firstname lastname` trimmed, or `"Unknown"`; activity title), `photo_thumbnail`
  (omitempty, data URL), `circles` (omitempty).
- GraphEdge: `id` (`"r-<relID>"` or `"ae-<actID>-<contactID>"`), `source`, `target`, `type`
  (`relationship`|`activity`), `label` (relationship type or activity title).
- Contact nodes: non-archived only. Relationship edges: **linked relationships only** (unlinked
  people are absent) and not filtered by archive status, so an edge can target a contact node
  that isn't in `nodes`. Activity nodes only for activities with ≥2 participants.
- Whole graph in one response, no params.

---

## 6. User

- `GET /api/v1/users/me` — controllers/admin_user_controller.go:36-60. `CurrentUserResponse`
  (models/dtos.go:280-297): `id`, `username`, `email` (may be `""` for OIDC accounts),
  `language` (`en de it es fr zh`), `date_format` (`eu us iso`), `is_admin`, `created_at`,
  `updated_at`, `custom_field_names` ([]string or `null`), `enabled_contact_fields`
  ([]string or `null`), `hide_empty_contact_fields` (bool, no `omitempty`; new in 1.8.0).
  Good "test connection" call.
- `GET /api/v1/users/custom-fields` — controllers/user_controller.go:471-497.
  `{"custom_field_names": [string]}` (never `null`: nil → `[]`).
- `GET /api/v1/users/enabled-contact-fields` — user_controller.go:539-559.
  `{"enabled_contact_fields": [string] | null}`; `null` = never configured, client applies its
  own defaults. Values are contact field keys the web UI shows **(inferred; the server does not
  validate them against a list)**.
- Writes: `PATCH /users/language`, `/users/date-format`, `/users/custom-fields`,
  `/users/enabled-contact-fields`, `/users/contact-field-display`, `POST /users/change-password`.
- The three field settings (controllers/user_controller.go, models/dtos.go) each replace the whole
  value and reply `{"message", "<key>": <new value>}`, with the key that `/users/me` uses:
  - `PATCH /users/enabled-contact-fields` takes `{"fields": [string] | null}`, each at most 50
    characters. The server accepts any key.
  - `PATCH /users/custom-fields` takes `{"names": [string]}`, each at most 100 characters. The
    server accepts duplicates; only the web UI refuses them (case-insensitive). The handler
    changes no contact: after a rename or a removal, a contact keeps its value in `custom_fields`
    under the old name. The web UI's delete text says otherwise.
  - `PATCH /users/contact-field-display` takes `{"hide_empty_contact_fields": bool}`, required.
- `POST /api/v1/users/change-password` (controllers/user_controller.go:680, `ChangePasswordInput` in
  models/dtos.go:209). Body `{"current_password", "new_password"}`, both required. Reply 200
  `{"message"}`. Read from the source of 1.8.0; upstream `main` behaves the same (2026-12-27).
  - It accepts an API token and revokes none. It uses the protected API rate limit (§7).
  - The checks run in this order. Demo mode comes after the first one.
    1. The new password: at least 8 characters, and strong enough (middleware/validation.go:87).
       Refusal: 400 `VALIDATION_ERROR`, details `{"NewPassword": "NewPassword is too weak. …"}`.
       Upstream `main` uses the JSON key, `new_password`, in both places (backend/api/api.go).
    2. The current password. Refusal: 400 `INVALID_INPUT`, details `{"field": "current_password",
       "reason": "Current password is incorrect"}`. It does not count toward the sign-in lock (§1.2).
    3. The new password differs from the current one. Refusal: 400 `INVALID_INPUT`, details `field`
       `"new_password"`. So this refusal proves that the account has the new password already. The app
       uses that after a lost reply (`MeerkatClient.changePassword`).
    4. At most 72 bytes (services/user_service.go:12). Refusal: 400 `VALIDATION_ERROR` with no
       details, message "password must not exceed 72 characters".
  - In demo mode the reply is 403 `FORBIDDEN`, "Password changes are disabled in demo mode".
  - The server does not trim either password.
  - An account that signs in only through OIDC has an empty stored password, so check 2 always
    refuses. No reply tells a client that an account is OIDC-only.

---

## 7. Cross-cutting

### Pagination
Only `GET /contacts`, `GET /notes`, `GET /activities` (and admin users) paginate: `page`
(1-based), `limit` (default 25, max 100, silently clamped), response `total`, `page`, `limit`
(echoing the clamped values). Offset-based. Everything else returns full lists.

### Error format (errors/middleware.go:13-24, 65-83)
```
{ "error": { "code": string, "message": string, "details": { ... } (omitempty) },
  "request_id": string (omitempty), "timestamp": RFC3339 UTC }
```
Codes (errors/errors.go:46-75): `UNAUTHORIZED`, `INVALID_CREDENTIALS`, `TOKEN_EXPIRED`,
`TOKEN_INVALID`, `FORBIDDEN`, `NOT_FOUND`, `ALREADY_EXISTS`, `CONFLICT`, `VALIDATION_ERROR`,
`INVALID_INPUT`, `MISSING_FIELD`, `RATE_LIMIT_EXCEEDED`, `INTERNAL_ERROR`, `DATABASE_ERROR`,
`EXTERNAL_SERVICE_ERROR`, `BUSINESS_LOGIC_ERROR`, `OPERATION_FAILED`. Common details keys:
`id`, `field`, `reason`, `operation`, `retry_after`, `retry_after_at`. `X-Request-ID` is echoed
or generated per request (middleware/request_id.go).

### NumericIDParamsMiddleware (middleware/id_params.go:16-26)
On all `/api/v1` routes: every path param (`:id`, `:rid`, `:eid`) must parse as uint64 > 0,
else 400 `INVALID_INPUT`, message "Invalid value for field 'id'", `details.reason` "must be a
positive integer", `details.field` = param name. Cross-user ids return 404, not 403.

### Rate limits (middleware/rate_limiter.go:234-263, 328-344)
Token bucket per client IP (`c.ClientIP()`), in memory:
- Protected API (`APIRateLimitMiddleware`): refill 1 per 600 ms (100/min), burst 500
  (env `API_RATE_LIMIT_BURST`).
- Auth routes (`/login`, `/register`, OIDC login/callback, password reset, strength check):
  refill 1 per 500 ms (120/min), burst 50 (env `AUTH_RATE_LIMIT_BURST`).
- `/health`, `/auth/oidc/config`, `/logout`: no limiter.
- 429 `RATE_LIMIT_EXCEEDED`, **no `Retry-After` header**, no rate-limit headers.
- Limiter runs before auth, so it is per IP, not per user. `TRUSTED_PROXIES` defaults empty
  → gin trusts no proxy → `ClientIP()` is the TCP peer. In the all-in-one image that peer is
  nginx on 127.0.0.1, so **all clients share one bucket** unless `TRUSTED_PROXIES` is set
  (main.go calls `SetTrustedProxies(nil)` when it is empty; checked in the source 2026-12-12). With
  only 127.0.0.1 trusted, gin keys on the next hop in `X-Forwarded-For`, such as a reverse proxy in
  front. Whether Jason's servers set `TRUSTED_PROXIES` is not known.
- Budget for a full sync: 500 burst ≈ 500 requests at once, then ~1.7/s.

### Sync / caching support
- **No `since`/`updated_after` filter, no change feed, no tombstones** anywhere in the REST API.
  Deletes are soft in the DB but deleted rows are never returned, so deletions are only
  detectable by absence in a full fetch.
- **No ETag / If-None-Match / Last-Modified on JSON.** The contact `ETag` column
  (`e-<id>-<updatedUnix>`, models/contact.go:151-170) is `json:"-"` and used only by CardDAV.
  CORS lists `If-None-Match` and exposes `ETag` for CardDAV's sake (main.go:104-110).
- `UpdatedAt` is real on `GET /contacts/:id` and on notes/activities/reminders/relationships/
  employment rows, but **zero on `GET /contacts` list items**. A contact's `UpdatedAt` does not
  change when only its notes/relationships/activities change **(inferred: GORM sets
  `updated_at` only on the row saved)**.
- Practical approach **(inferred)**: periodic full refresh — `GET
  /contacts?limit=100&include_archived=true&includes=relationships` (pages of 100), plus
  per-contact detail fetches on demand; cache photos by `photo` filename.
- CardDAV (`/carddav/`, if `CARDDAV_ENABLED`) has per-contact ETags but authenticates with
  **password via Basic auth; API tokens are refused** (carddav/auth_test.go:213), and it
  carries no relationship data beyond what vCard maps. Out of scope here.

---

## 8. Write endpoints that exist (one line each, for later)

Write semantics and the app's write protocol: ADR-0011. `PUT /contacts/:id` clears any
`ContactInput` field the body leaves out; no write checks `If-Match` or `updated_at`.
`DELETE /contacts/:id/profile_picture` is on Meerkat's `main` after 1.8.0, not in 1.8.0.

- Contacts: `POST /contacts`, `PUT /contacts/:id`, `DELETE /contacts/:id`, `POST /contacts/:id/archive`, `POST /contacts/:id/unarchive`, merge/duplicates/import (skipped).
- Relationships: `POST /contacts/:id/relationships`, `PUT|DELETE /contacts/:id/relationships/:rid`.
- Employment: `POST /contacts/:id/employment-history`, `PUT|DELETE …/:eid`, `POST …/:eid/end`.
- Photo: `POST /contacts/:id/profile_picture`.
- Notes: `POST /contacts/:id/notes`, `POST /notes`, `PUT|DELETE /notes/:id`.
- Activities: `POST /activities`, `PUT|DELETE /activities/:id`.
- Reminders: `POST /contacts/:id/reminders`, `PUT|DELETE /reminders/:id`, `POST /reminders/:id/complete`, `DELETE /reminder-completions/:id`.
- User: `PATCH /users/{language,date-format,custom-fields,enabled-contact-fields,contact-field-display,carddav-circle-filter}`, `POST /users/change-password`.
- Auth/session: `POST /login`, `/logout`, `/register`, `/password-reset/{request,confirm}`, `/check-password-strength`; API tokens `POST /api-tokens`, `DELETE /api-tokens/:id`.

---

## 9. Open questions the source cannot settle

Probed 2026-12-03 against Jason's 1.8.0 server (118 contacts) with read-only `GET` requests.
A probe result is true for that server only. Other servers can differ.

1. **Deployment.** Partly settled. `server: nginx` is on every response, `/` serves the web
   frontend, JSON is gzipped when the client sends `Accept-Encoding: gzip`, and security headers
   appear twice. This agrees with the all-in-one image, but SWAG is also nginx, so the probe
   cannot prove it. OIDC is off (`/auth/oidc/config` returns `{"enabled":false}`). Not probed:
   `TRUSTED_PROXIES` (a test needs more than 500 requests to empty the bucket) and
   `JWT_EXPIRY_HOURS` (a test needs a password login).
2. **`null` vs `[]`.** Settled for this server:
   - `GET /contacts?includes=relationships`: a contact with no relationships has
     `"relationships": []`. Without `includes`, the value is `null`.
   - `GET /contacts?includes=notes,reminders`: a contact with no notes or reminders has no
     `notes` or `reminders` key (`omitempty`). Decode the keys as optional.
   - `GET /contacts/:id`: empty `notes`, `reminders`, `activities` and `employment_histories`
     are also absent; empty `relationships` is `[]`.
   - `GET /contacts/:id/notes` and `GET /contacts/:id/reminders` with none: `[]`.
   - `GET /reminders/upcoming` with none: `{"reminders": []}`.
   - `GET /contacts/circles` with no circles: `null` (probed 2026-12-09 on the dev server).
3. **Server timezone.** Settled 2026-12-12: the dev server's process runs in UTC. The SQLite
   driver (glebarez/go-sqlite 1.23.0) writes each time with its local offset and reads the offset
   back, so a stored `CreatedAt` that ends in `Z` was written in UTC. Separately, 1.8.0 takes
   "today" for reminders from `REMINDER_TIMEZONE` (default `UTC`).
4. **Birthday strings.** Settled for this server: all 43 non-empty contact birthdays,
   anniversaries and relationship birthdays are `YYYY-MM-DD` (40) or `--MM-DD` (3).
   278 values are `""`.
5. **`fields=<invalid>`.** Still works on 1.8.0: `GET /contacts?fields=bogus` returns real
   `CreatedAt` and `UpdatedAt`; without `fields`, list items show `0001-01-01T00:00:00Z`. It is
   still accidental, so a future version can remove it. Note the keys are `CreatedAt` and
   `UpdatedAt`, not `created_at`.
6. **OIDC cookie scrape.** Not testable on this server: OIDC is off.
7. **Snapshot with details (issue #11).** Probed 2026-12-04. `GET /contacts?includes=relationships,notes,activities,reminders,employment_history&include_archived=true&limit=100`
   against `includes=relationships` only, 2 pages each:
   - Size: page 1 is 168,449 bytes of JSON against 160,830 (+5 %), 48,271 bytes on the wire
     with gzip against 46,672. Page 2 is the same for both. Each page takes under 0.06 s.
     Thumbnails are 67,139 bytes of the JSON (33 of 118 contacts have one).
   - This server holds little detail: 8 notes (474 characters), 3 employment entries, no
     activities, no reminders (`GET /activities` and `GET /reminders` are empty). The size result
     does not hold for a server with many notes: a note can hold 5,000 characters.
   - Empty detail lists are **absent** (`omitempty`) for `notes`, `activities`, `reminders` and
     `employment_histories`; empty `relationships` is `[]`. No value is `null`.
   - Activity participants: **not included.** The list preloads `Activities` only
     (contact_controller.go:203-206, `Preload(association, …)` with no nested `Contacts`), so
     each activity carries no `contacts`. Participants are the contacts whose `activities` hold
     the same activity id. Read from the source; not probed, because this server has no activities.
   - Field use on this server (contacts with a non-empty value): `phones` 70, `emails` 42,
     `birthday` 42, `addresses` 13, `urls` 7, `organization` 3, `middle_name` 2, `gender` 1,
     all others 0. The scalar `phone`, `email` and `address` have the same counts as the lists;
     they are legacy copies.
   - `GET /users/me` here: `enabled_contact_fields` is `null` and `hide_empty_contact_fields` is
     `false`. The web UI reads `null` as every field in `CONTACT_FIELDS` except `role` and
     `work_information` (frontend/src/contactFields.ts, `DEFAULT_ENABLED_CONTACT_FIELDS`).
