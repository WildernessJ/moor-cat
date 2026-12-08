# Pitfalls — Moor Cat

- **A new worktree has no `docs/coding-workflow.md`.** The file is a gitignored link to Jason's
  doctrine folder, so `git worktree add` does not copy it, and the CLAUDE.md import finds nothing.
  A session or subagent that starts in a worktree does not get the coding workflow rules. Point
  it at the main checkout's copy. (Found 2026-12-07, #23.)
- **A UI test finds no search field on a tab until it pulls the list down.** On the Journal tab,
  `app.searchFields` is empty until `swipeDown()` opens the iOS search drawer. The Contacts tab
  shows its field at launch. (Probed 2026-12-07, #23.)
