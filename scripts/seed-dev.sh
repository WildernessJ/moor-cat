#!/bin/sh
# Fills an empty Meerkat account with made-up test data (#33). See scripts/seed-dev.swift.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$root/build"
swiftc -swift-version 6 -warnings-as-errors -parse-as-library -O \
  -target "$(uname -m)-apple-macosx26.0" -module-name SeedDev \
  "$root/scripts/seed-dev.swift" -o "$root/build/seed-dev"
exec "$root/build/seed-dev"
