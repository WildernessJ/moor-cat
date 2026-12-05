# Pitfalls — Moor Cat

- **Create `build/` before you send output there in a fresh worktree.** `make test > build/test.log`
  fails with "no such file or directory" when `build/` does not exist yet, because the shell opens
  the log before `make` runs. Run `mkdir -p build` first.
