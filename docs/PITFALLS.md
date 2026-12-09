# Pitfalls — Moor Cat

- **Meerkat's `main` branch has endpoints that no release has.** A fresh clone of
  `meerkatcrm/meerkat-crm` is on `main`, which has routes that 1.8.0 lacks, such as
  `DELETE /contacts/:id/profile_picture` (2026-12-09). Run `git checkout v<ver>` before you read
  `backend/routes/routes.go` or a handler, and check the oldest supported tag (ADR-0009) as well.
