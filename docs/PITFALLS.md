# Pitfalls — Moor Cat

- **Never let URLSession store cookies.** Meerkat's `AuthMiddleware` reads the `auth_token` cookie
  before the `Authorization` header, so a stale cookie overrides a valid API token and gives 401s
  (`docs/meerkat-api-1.8.0.md`, section 1.1).
