# Pitfalls — Moor Cat

- **`ImageRenderer` cannot draw a `Form` or `List`.** It renders the yellow "unsupported view"
  placeholder, so the CLAUDE.md render check fails for Settings-style screens. Host the view in a
  `UIWindow` with `UIHostingController` and use `drawHierarchy` instead. (Found 2026-12-07, #42.)
