# Architecture Decision Records — Index

| ID | Title | Status | Date |
|---|---|---|---|
| [ADR-0001](ADR-0001-name-scope-license.md) | Name, scope, code provenance and license | Accepted | 2026-12-02 |
| [ADR-0002](ADR-0002-directory-snapshot.md) | One directory snapshot feeds search and the contact page | Accepted | 2026-12-03 |
| [ADR-0003](ADR-0003-sealed-offline-snapshot.md) | The offline snapshot is a sealed file, keyed by the account's credentials | Accepted | 2026-12-03 |
| [ADR-0004](ADR-0004-snapshot-holds-contact-details.md) | The snapshot holds each contact's details, and edits never start from it (addendum 2026-12-23: activities come from `GET /activities`) (2026-12-27: the "hides empty fields" part is superseded by ADR-0021) | Accepted | 2026-12-04 |
| [ADR-0005](ADR-0005-sealed-photo-cache.md) | Full photos are sealed files, one per photo, fetched on demand | Accepted | 2026-12-04 |
| [ADR-0006](ADR-0006-export-compliance.md) | Export compliance: no non-exempt encryption, and no App Store in France for now | Accepted | 2026-12-04 |
| [ADR-0007](ADR-0007-tab-bar-root.md) | Top-level screens are tabs, and a tab shows only when the account uses its field (addendum 2026-12-06: Reminders has no field and always shows; addendum 2026-12-07: Journal shows only with a journal note; addendum 2026-12-09: Journal always shows, Settings can hide Reminders, Birthdays and Journal; addendum 2026-12-10: no tab bar when Contacts is the only tab; addendum 2026-12-23: the Activities tab, five tabs at most) | Accepted | 2026-12-06 |
| [ADR-0008](ADR-0008-journal-in-snapshot.md) | The journal rides in the snapshot | Accepted | 2026-12-07 |
| [ADR-0009](ADR-0009-supported-meerkat-versions.md) | Moor Cat supports Meerkat 1.5.0 and later, and detects what an older server lacks | Superseded by ADR-0012 | 2026-12-08 |
| [ADR-0010](ADR-0010-privacy-manifest-and-label.md) | Privacy manifest declares UserDefaults only, and the App Store label is "Data Not Collected" | Accepted | 2026-12-08 |
| [ADR-0011](ADR-0011-editing-design.md) | The app edits every resource it shows, online only, with a check for changes before each write (note 2026-12-11: its example that 1.5.0 cannot turn a reminder flag off is wrong; measured on 1.7.0, which has the same handler, a PUT turns both flags off, #78) (2026-12-18: the "no contact delete" part is superseded by ADR-0016) | Accepted | 2026-12-09 |
| [ADR-0012](ADR-0012-require-meerkat-1-8.md) | Moor Cat supports Meerkat 1.8.0 and later (enacted in PR #105) | Enacted | 2026-12-12 |
| [ADR-0013](ADR-0013-trunk-based-releases.md) | Trunk-based development, with a tag for each release | Accepted | 2026-12-18 |
| [ADR-0014](ADR-0014-stay-on-upstream-meerkat.md) | Stay on upstream Meerkat, and ship 1.0 whatever upstream does | Superseded by ADR-0019 (2026-12-21) | 2026-12-18 |
| [ADR-0015](ADR-0015-paced-thumbnail-fill.md) | Thumbnails sent as paths are fetched after each refresh, paced under the rate limit | Accepted | 2026-12-18 |
| [ADR-0016](ADR-0016-parity-with-the-web-app.md) | 1.0 matches Meerkat's web app for daily use, contact delete included | Accepted | 2026-12-18 |
| [ADR-0017](ADR-0017-local-network-http.md) | Plain HTTP only to a server on the local network or Tailscale, after a warning | Accepted | 2026-12-19 |
| [ADR-0018](ADR-0018-route-labels-and-milestones.md) | Route labels, milestones and issue forms, because the repo is public | Accepted | 2026-12-20 |
| [ADR-0019](ADR-0019-track-upstream-main.md) | Track upstream Meerkat `main` on a test server, and contribute upstream (supersedes ADR-0014) | Accepted | 2026-12-21 |
| [ADR-0020](ADR-0020-reminder-history-on-demand.md) | Completed reminders are loaded when the contact page opens, and are not in the snapshot | Accepted | 2026-12-24 |
| [ADR-0021](ADR-0021-field-settings.md) | The contact page follows "hide empty fields", and a settings write is one change to the server's list (addendum 2026-12-30: the birthday filter is sent whole) | Accepted | 2026-12-27 |
| [ADR-0022](ADR-0022-widget-digest.md) | Widgets read a small sealed digest in an App Group, never the snapshot | Accepted | 2026-12-27 |
| [ADR-0023](ADR-0023-detect-meerkat-2.md) | One flag detects Meerkat 2.0, and the oldest supported version stays 1.8.0 (enacted in PR #174) | Enacted | 2026-12-28 |
| [ADR-0024](ADR-0024-github-release-1-1.md) | 1.1.0 is a GitHub release only, and 1.2 replaces 1.0.0 in App Review | Accepted | 2026-12-28 |
| [ADR-0025](ADR-0025-life-events-from-export.md) | On Meerkat 2.0, the refresh reads life events from the CSV export | Accepted | 2026-12-29 |
| [ADR-0026](ADR-0026-item-photos.md) | Photos of notes and activities use the sealed photo store, and Save sends them last | Accepted | 2026-12-29 |
| [ADR-0027](ADR-0027-ci-local.md) | When GitHub gives CI no runner, the same steps on the Mac let a session merge | Accepted | 2026-12-30 |
| [ADR-0028](ADR-0028-bulk-edit.md) | A bulk edit sends only the change, with no fresh GET, and a refresh follows it | Accepted | 2026-12-30 |
