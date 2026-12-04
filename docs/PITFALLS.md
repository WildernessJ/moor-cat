# Pitfalls — Moor Cat

## A seed run empties the dev server's rate-limit bucket (2026-12-04)
`make seed-dev` sends about 6,600 requests and keeps Meerkat's per-IP bucket empty for about an
hour. Other requests from the Mac to that server meanwhile get 429 (a `jq .total` reads
`null`). Do not run live checks or probes against the dev server during a seed.

## Swift `print` output is buffered when stdout is a file (2026-12-04)
A Swift script run with `> file` writes its `print` lines only at exit, so the log of a running
seed looks empty. Read progress from the server instead, or flush stdout in the script.
