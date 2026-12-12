# Pitfalls — Moor Cat

## `docker inspect` on a Meerkat container prints its secrets (2026-12-11)
`docker inspect meerkat-*` shows the environment, including `ENCRYPTION_KEY` and `JWT_SECRET`.
A filter on `SECRET` alone let `ENCRYPTION_KEY` through. Read single fields with
`docker inspect -f` instead, or drop every `Env` line.
