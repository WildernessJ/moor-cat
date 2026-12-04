# Pitfalls — Moor Cat

- **Run `gh pr merge` as its own command.** The repo allows `Bash(gh pr merge:*)`, but a command
  that adds other steps (`--delete-branch`, `git worktree remove`, `git pull`) goes to the auto-mode
  classifier, which refused one on 2026-12-04. Merge first; clean up in separate commands.
- **`make live-check` prints nothing until it ends when stdout is a file.** `scripts/live-check.swift`
  has no `setvbuf` line, unlike `seed-dev.swift` (#37). On the dev server the run takes about 35
  minutes; wait for the exit, not for progress lines.
