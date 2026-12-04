#!/bin/sh
# Fails when a UI test calls typeText outside replaceText(in:with:) (#5).
# XCUITest logs the first characters of typed text in the result bundle, so a typed API token
# would be saved to disk. replaceText refuses secure fields; this check makes it the only way in.
# Limit: it finds replaceText by name, so a second function with that name would also pass.
set -eu
cd "$(dirname "$0")/.." >/dev/null
status=0
for file in MoorCatLiveUITests/*.swift; do
    awk -v file="$file" '
        /func replaceText\(/ { inside = 1; depth = 0; opened = 0 }
        {
            line = $0
            if (!inside && line ~ /typeText/) {
                printf "%s:%d: typeText outside replaceText(in:with:); paste instead (#5)\n", file, NR
                bad = 1
            }
            if (inside) {
                o = gsub(/\{/, "{", line)
                c = gsub(/\}/, "}", line)
                depth += o - c
                if (o > 0) opened = 1
                if (opened && depth <= 0) inside = 0
            }
        }
        END { exit bad }
    ' "$file" || status=1
done
exit $status
