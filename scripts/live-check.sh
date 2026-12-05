#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$root/build"
swiftc -swift-version 6 -warnings-as-errors -parse-as-library -O \
  -target "$(uname -m)-apple-macosx26.0" -module-name LiveCheck \
  "$root/MoorCat/Domain/Directory.swift" \
  "$root/MoorCat/Domain/ContactDetails.swift" \
  "$root/MoorCat/Domain/Employment.swift" \
  "$root/MoorCat/Domain/Timeline.swift" \
  "$root/MoorCat/Domain/Reminders.swift" \
  "$root/MoorCat/Meerkat/MeerkatClient.swift" \
  "$root/scripts/live-check.swift" \
  -o "$root/build/live-check"
exec "$root/build/live-check"
