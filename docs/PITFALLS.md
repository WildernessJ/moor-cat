# Pitfalls — Moor Cat

## Old Meerkat containers: env names and image tags differ (2026-12-11)
`ghcr.io/meerkatcrm/meerkat-crm:1.7.0` reads `JWT_SECRET_KEY`, not `JWT_SECRET`, and crashes at
start without it. The image has no `1.7.1` tag; `1.7.0`, `1.6.2` and `1.6.0` exist. On 1.7.0,
`POST /login` returns no token in the body (it sets a cookie): get an API token with
`POST /api-tokens` and that cookie.

## Live UI test: assertions about headers depend on scroll position (2026-12-11)
A List draws only the rows near the screen, so `staticTexts["X"].exists` changes when a page
grows. #78 added an "Add Reminder" section and exposed a timeline assertion that had passed
by luck since #77. Assert the relation you mean (a row above a header), not bare existence.
