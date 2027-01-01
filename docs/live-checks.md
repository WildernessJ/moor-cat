# Live checks

What `make live-check` and `make live-ui-test` do, and how to run them. The rules that must never be
broken are also in `AGENTS.md`.

## Read-only checks

Both run against a real server. Set `MEERKAT_URL` and `MEERKAT_TOKEN` in the environment, never as arguments.

`make live-check`
compares derived relationships (with their gender), job order and notes with Meerkat's per-contact endpoints,
every activity and its participants, also those with no participants, with `GET /activities`, reminders with
`GET /reminders`, circle members with `GET /contacts?circle=`, and journal notes with `GET /notes`, and on
Meerkat 2.0 each contact's life events with `GET /contacts/:id/life-events` (#151, ADR-0025) and gifts with
`GET /contacts/:id/gifts` (#153), and the upcoming birthdays with the part that `GET /contacts/birthdays`
lists (this month and next, cut after two weeks and five entries, #192), and fetches each photo of a note or
an activity (#173), and checks that every contact with a photo has a thumbnail, fetching each one a server
sends as a path (#118).

## The live UI suite

`make live-ui-test` drives the app on the simulator and saves screenshots to `build/LiveUI-*.xcresult`. 
`make widget-ui-test` runs `WidgetUITests`, which adds the two widgets to the simulator's Home Screen, taps them and
leaves them there (#143). Run it when widget code changes; `make live-ui-test` skips it. Each UI test stops
after 15 minutes and records screenshots, not video: a hung test once ran for four hours and wrote 21 GB. Give
each loop in a UI test a limit (convention, not enforced), and go back with `backToRoot`, which has one. A new
simulator lists the app in the widget gallery only after a few minutes.

## Sign-in and password checks

With `MEERKAT_USERNAME` and `MEERKAT_PASSWORD` also set, live-check creates a token by password sign-in, uses
it, revokes it and expects 401, and the live UI test signs in with the password and signs out.

On Meerkat 2.0, live-check then starts a browser sign-in (#145), approves it with a password session as
Meerkat's web page does, gets the token through the app's client, uses it, revokes it and expects 401, and
checks that a denied one gives no token. On 1.8.0 it checks that the app reports browser sign-in as
unsupported. On 2.0, `testBrowserSignIn` opens the browser from the app and approves the sign-in with a
password session while the browser is up. Never run either with a wrong password: Meerkat locks the account
from the 5th failed sign-in. With the password and `MEERKAT_ALLOW_WRITES=1`, live-check also changes that
account's password to a temporary one through the app's client, checks that the first token still works, signs
in with the temporary password, changes it back, signs in with the old one and revokes its test tokens (#162).
It changes the password back after a failed step too. The live UI test changes the password in Settings and
changes it back. The temporary password is `MEERKAT_PASSWORD` followed by ` moorcat-live-check` or `
moorcat-ui-test` (each starts with a space). If a run stops before it changes the password back, sign in with
that one.

## Write checks

With `MEERKAT_ALLOW_WRITES=1`, live-check then creates, edits and deletes a test note on a contact and one in
the journal, then creates, edits, completes, skips and deletes test reminders on a contact (a skip must add no
record to `GET /contacts/:id/reminder-completions`; a completion must add one) and deletes the completion
records that they logged (the contact's other records must stay, #158), then creates a test activity with two
of the first three unarchived contacts, edits it (title only, then each change of participants, a cleared
location and no participants, when the app's activities download must still hold it) and deletes it, then
creates one with no participants, runs the failed-POST check on it and deletes it (#157), then creates an
unlinked test relationship on the first unarchived contact, runs the failed-POST check on it, edits it, links
it to the second contact, unlinks it and deletes it, then on a test contact of its own creates two current
jobs, runs the failed-POST check, edits the later job, ends it and deletes both, checking after each step that
the contact's organization, department, job title and role are what the app's patch predicts, all through the
app's write layer, and deletes that contact with the cleanup delete (see below). On Meerkat 2.0 it also adds a
photo to each test note and to the first test activity, replaces it, checks that a text edit keeps it, and
removes it twice (#173, ADR-0026).

On Meerkat 2.0, on a test contact of its own it then creates a life event with a note that is hard to read
from a CSV, runs the failed-POST check, takes the year off its date and deletes it. After each step it checks
that a GET of the contact's list is what the app's patch predicts, and before the delete that a fresh snapshot
holds the same event (#151). It deletes that contact with the cleanup delete.

On two more test contacts it creates a gift for both with notes that are hard to read from a CSV, runs the
failed-POST check, changes only the title (both contacts must stay), marks the gift as given, takes one
contact off it and deletes it. After each step it checks that a GET of each contact's list is what the app's
patch predicts, and before the delete that a fresh snapshot holds the same gift (#153). It deletes both
contacts with the cleanup delete.

On two more test contacts it sends each kind of bulk edit twice: a circle added and removed, a text that one
contact keeps and then one that replaces it, a city with an organization, archive and unarchive. It checks
both contacts with raw GETs each time (the second time must report 0 updated), and deletes both with the
cleanup delete, also after a failed step (#195).

Then on another test contact with a birthday it switches the birthday reminder on, puts the reminder a year
later, changes only the birthday's year, changes the birthday and clears it through the app's
`BirthdayReminderWriter`, checks with a GET of the contact's reminders that the reminder is made as Meerkat's
web app makes it, comes back to the next occurrence, moves to the new birthday's next occurrence and then goes
(#123), and deletes that contact with the cleanup delete.

Last it creates a test contact, runs the failed-POST check on it and edits it (last name, emptied emails, a
custom field, circles) through the write layer, uploads a photo to it twice (a new `photo` name each time, a
400×400 photo and a 48×48 thumbnail served). On Meerkat 2.0 it then removes the photo twice and checks that
none is served (#114). Then it puts a test reminder on it, archives it and unarchives it through the write
layer, and checks after each step that a GET of the contact is what the app's archive patch predicts and that
the contact's reminders are gone (#124).

Then it links a test relationship of the first unarchived contact to it and makes a test activity with both,
deletes the test contact through the write layer, and checks that the contact answers 404, the relationship
stays unlinked and the activity stays without it, as the app's delete patch predicts. On Meerkat 2.0 it then
finds the contact in the trash, restores it through the app's client, and checks with GETs that its fields and
a test life event are as before the delete, that the relationship stays unlinked and that the activity has the
contact again. It deletes the contact again through the write layer, deletes it for good, and checks that the
trash does not list it and that the contact answers 404 (#152). Then it deletes the relationship and the
activity.

Last it changes each of the account's field settings through the app's client, checks each with a GET, and
puts the exact old values back, also after a failed step (#161).

On Meerkat 2.0 it also writes the 2.0 fields: a contact's note, pronouns and typed gender, a relationship's
dates, an activity's end date, the hidden Employment History and Gifts, the "Me" contact (#85), and each mode
of the birthday filter. After each change of the mark or the filter it compares the upcoming birthdays with
the server's (#192). On 1.8.0 it says that it skips them.

After a failed step it deletes what it made, the contact with the cleanup delete: a plain `DELETE
/contacts/:id`, and on Meerkat 2.0 also a `DELETE /trash/contacts/:id` for that one id, so that no test
contact stays in the trash. `MEERKAT_WRITES_ONLY=1` stops after that. Never call `DELETE /trash/contacts`
(Empty Trash) in live-check or in the live UI test: the trash can hold real contacts (convention, not
enforced).

## Writes in the live UI test

The same flag makes the live UI test add a reminder, complete it with a swipe and delete its record on the
contact page (#158), add a note on a contact, find it with the Contacts search and delete it from its page
(#194), on Meerkat 2.0 make two contacts, select both, add a new circle to them and delete them for good
(#195), add an activity on a contact and delete it, add a circle's people in a new activity and cancel it
(#189), add one with no people on the Activities tab and delete it (#157), and add a relationship whose
contact it makes in the picker, then delete both (#159), and flip Hide Empty Fields and back, then add, rename
and remove a custom field (#161). On Meerkat 2.0 it also fills the 2.0 fields on a test contact, adds a
profile photo and removes it (#114), adds a reminder, marks the contact as deceased and deletes the reminder
in the question that follows (#188), adds a gift, edits it, marks it as given and deletes it (#153), adds an
anniversary as a life event, edits it and deletes it (#151), adds a note with a photo from the simulator's
library, replaces and removes the photo and deletes the note (#173), marks the contact as "Me", hides
Employment History and puts all of it back (#85). Then it deletes the contact, restores it from the trash,
deletes it again and deletes it for good (#152). It skips all of this when the account already has a "Me"
contact. In `testBirthdayFilter` it sets the birthday filter to one circle, sees the Birthdays tab say so and
puts All Contacts back, then puts the account's old filter back through the API (#192). Writes are off by
default because live-check is sometimes pointed at a server with real data.

## Which server, and how long

A full live-check on the 1.8.0 dev server takes about 45 minutes: four paced requests for each of about 1,000
contacts. For a change that affects only Meerkat 2.0, run it there with `MEERKAT_ALLOW_WRITES=1` and
`MEERKAT_WRITES_ONLY=1`, which also does a full refresh. A server that holds no records of a kind proves
nothing about that kind: add some made-up ones to a test server before the comparison (#151).
