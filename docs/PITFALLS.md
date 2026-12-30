# Pitfalls — Moor Cat

## `gh pr checks --watch` right after `gh pr create` gives up at once
GitHub needs some seconds to register the run. Until then the command prints "no checks reported" and exits 1,
which is not a failed check. Find the run with `gh run list --branch <branch>`, then use
`gh run watch <id> --exit-status`.
