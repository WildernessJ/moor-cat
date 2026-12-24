---
status: Accepted
date: 2026-12-06
deciders: Jason, Claude
phase: —
---

# ADR-0007: Top-level screens are tabs, and a tab shows only when the account uses its field

## Context

Before #20 the app had one top-level screen, the contact list. The 1.0 plan adds more top-level
screens: birthdays (#20), upcoming reminders (#21) and the journal (#23). The way the first one is
reached is the pattern the next ones copy. An account can switch the birthday field off in
Meerkat; the contact page then hides birthdays.

## Decision

The signed-in root is a `TabView`. Each tab owns a `NavigationStack` and applies
`contactDestinations()`, the one place that makes `ContactView` a navigation destination.
`RootTab.visible(for:)` derives the visible tabs from the account's field settings: with the
birthday field off there is no Birthdays tab. With only one visible tab, the root is a plain
`NavigationStack` with no tab bar.

## Alternatives considered

- **A toolbar button on the contact list that pushes each screen:** the smallest change, but it
  hides the screens, and each new screen adds another button.
- **Keep the Birthdays tab and explain that the field is off:** rejected by Jason. An account
  with birthdays off does not use them, and an empty tab takes space for nothing.

## Consequences

- **Positive:** #21 and #23 each add one tab and one case to `RootTab`. Every tab opens contacts
  the same way.
- **Negative / trade-offs:** the tab bar covers the bottom rows; the live UI test skips rows under
  it. When a refresh changes which tabs show, the root view is rebuilt and loses its navigation
  path.

## Confirmation

`RootTabTests` pins `RootTab.visible(for:)`. The live UI test opens a contact from the Birthdays
tab. Convention, not enforced: nothing stops a new screen from adding its own
`navigationDestination` for `ContactID`.

## Addendum 2026-12-06: the Reminders tab always shows

Reminders (#21) has no field in Meerkat. An account cannot switch reminders off, so the
Reminders tab always shows. `RootTab.visible(for:)` always returns Contacts and Reminders. The
tab bar is now permanent, and the root with no tab bar is gone. Only Birthdays still depends on
a field. When a refresh removes the selected tab, the root selects Contacts.

## Addendum 2026-12-07: the Journal tab shows only when the account has a journal note

The journal (#23) has no field in Meerkat. An account that has no journal note does not use the
journal, and an empty tab takes space for nothing. So the Journal tab shows only when the
snapshot holds at least one journal note. It comes last: Contacts, Reminders, Birthdays,
Journal. `RootTab.visible(for:)` now takes the whole snapshot, because the journal is data, not
a field setting. Before the first snapshot loads, no Journal tab shows. When a refresh brings
the first journal note, or removes the last one, the tab bar changes and the root loses its
navigation path, as it does for Birthdays.

## Links

- PR #59 (#20).
- #21: the Reminders tab.
- #23: the Journal tab. ADR-0008: the journal rides in the snapshot.

## Addendum 2026-12-09: the Journal tab always shows, and Settings can hide the optional tabs

Since #77 the app writes journal notes, and the Journal tab holds the only way to start one. An
account with no journal note had no Journal tab, so the app could not make its first journal
note. Jason decided (2026-12-09):

- The Journal tab always shows. With no journal notes it shows an empty state with a New
  Journal Note button. This replaces the 2026-12-07 addendum.
- Settings gets one switch each for the Reminders, Birthdays and Journal tabs, on by default.
  The choices are a device preference (UserDefaults), like the maps app. Contacts always shows.
- With the birthday field off in Meerkat, the Birthdays tab stays hidden whatever its switch
  says, as before.
- When a switch hides the selected tab, the root selects Contacts, as it does for a refresh.

## Addendum 2026-12-10: no tab bar when Contacts is the only tab

Jason decided (2026-12-10): when the Settings switches, or the birthday field off in Meerkat,
leave only Contacts, the app shows the Contacts screen with no tab bar. A tab bar with one tab
takes space and offers no choice. This replaces "the tab bar is now permanent" in the
2026-12-06 addendum. When a switch brings a tab back, the tab bar returns. The change between the
two layouts resets the navigation path, as a change of tabs already does. Settings is one sheet
on the root (#97), so it stays open while the last optional tab is switched off.

## Addendum 2026-12-23: the Activities tab

The app showed an activity only on the pages of its participants, so an activity with no
participants was invisible (#157). The Activities tab lists every activity, newest first, with
search. It is also a place to add an activity with no people.

- The order is Contacts, Reminders, Birthdays, Activities, Journal.
- The tab always shows, also with no activities, for the same reason as Journal: its empty state
  has a New Activity button.
- Settings gets a switch for it, on by default, like the other optional tabs.
- Five tabs is the limit. An iPhone tab bar shows five; with a sixth, iOS puts the last ones
  under "More". A sixth top-level screen needs another way in.
