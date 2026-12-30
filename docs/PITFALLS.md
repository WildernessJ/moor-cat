# Pitfalls — Moor Cat

## A full live-check on the 1.8.0 dev server takes about 45 minutes
It compares each of about 1,000 contacts, with four paced requests for each one. For a change that affects
only Meerkat 2.0, do not run it: run live-check with `MEERKAT_ALLOW_WRITES=1` and `MEERKAT_WRITES_ONLY=1`,
which also does a full refresh. A server that holds no records of a kind proves nothing about that kind: add
some made-up ones to a test server before the comparison (#151).

## `gh pr checks --watch` right after `gh pr create` gives up at once
GitHub needs some seconds to register the run. Until then the command prints "no checks reported" and exits 1,
which is not a failed check. Find the run with `gh run list --branch <branch>`, then use
`gh run watch <id> --exit-status`.
