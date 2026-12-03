#!/bin/sh
# Checks Moor Cat's derived relationships against a real Meerkat server.
# Usage: MEERKAT_URL=https://meerkat.example.org MEERKAT_TOKEN=meerkat_... scripts/live-check.sh
# The token is read from the environment only and never printed.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$root/build"
swiftc -swift-version 6 -warnings-as-errors -parse-as-library -O \
  -target "$(uname -m)-apple-macosx26.0" -module-name LiveCheck \
  "$root/MoorCat/Domain/Directory.swift" \
  "$root/MoorCat/Meerkat/MeerkatClient.swift" \
  "$root/scripts/live-check.swift" \
  -o "$root/build/live-check"
exec "$root/build/live-check"
