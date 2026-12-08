# Pitfalls — Moor Cat

- **iOS shows "Save Password?" about 5 s after a password sign-in, from a system process.**
  `app.sheets` does not see it, and it takes the next tap. `testPasswordSignIn` waits for a
  "Not Now" button in SpringBoard or the app and taps it; which of the two matched is not
  recorded. (Found 2026-12-08, #24.)
