#!/bin/sh
# Compile scripts/live-check.swift and the app domain files it uses into build/live-check.
# Needs no credentials and no network. `make test-build` runs it, so a domain change that
# breaks live-check fails before merge (#52).
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$root/build"
swiftc -swift-version 6 -warnings-as-errors -parse-as-library -O \
  -target "$(uname -m)-apple-macosx26.0" -module-name LiveCheck \
  "$root/MoorCat/Domain/CalendarDay.swift" \
  "$root/MoorCat/Domain/ContactID.swift" \
  "$root/MoorCat/Domain/PartialDate.swift" \
  "$root/MoorCat/Domain/Directory.swift" \
  "$root/MoorCat/Domain/ContactDetails.swift" \
  "$root/MoorCat/Domain/BirthdayFilter.swift" \
  "$root/MoorCat/Domain/Birthdays.swift" \
  "$root/MoorCat/Domain/BulkEdit.swift" \
  "$root/MoorCat/Domain/MeerkatRelease.swift" \
  "$root/MoorCat/Domain/Employment.swift" \
  "$root/MoorCat/Domain/PeriodDate.swift" \
  "$root/MoorCat/Domain/Timeline.swift" \
  "$root/MoorCat/Domain/Reminders.swift" \
  "$root/MoorCat/Domain/LifeEvents.swift" \
  "$root/MoorCat/Domain/Gifts.swift" \
  "$root/MoorCat/Domain/PhotoUpload.swift" \
  "$root/MoorCat/Domain/Trash.swift" \
  "$root/MoorCat/Domain/BirthdayReminder.swift" \
  "$root/MoorCat/Meerkat/MeerkatClient.swift" \
  "$root/MoorCat/Meerkat/ExportFile.swift" \
  "$root/MoorCat/Meerkat/JSONValue.swift" \
  "$root/MoorCat/Meerkat/MeerkatWrites.swift" \
  "$root/MoorCat/Meerkat/NoteResource.swift" \
  "$root/MoorCat/Meerkat/ReminderResource.swift" \
  "$root/MoorCat/Meerkat/ActivityResource.swift" \
  "$root/MoorCat/Meerkat/RelationshipResource.swift" \
  "$root/MoorCat/Meerkat/JobResource.swift" \
  "$root/MoorCat/Meerkat/LifeEventResource.swift" \
  "$root/MoorCat/Meerkat/GiftResource.swift" \
  "$root/MoorCat/Meerkat/ContactResource.swift" \
  "$root/MoorCat/App/BirthdayReminderWriter.swift" \
  "$root/scripts/live-check.swift" \
  -o "$root/build/live-check"
