# Pitfalls — Moor Cat

## A CI job cancelled after 15 minutes with no steps had no runner (2026-12-27)

GitHub can fail to give the `xcode-27` job a runner. The check then shows as failed after 15
minutes, with no steps and no log. The run's annotation says "The job was not acquired by Runner".
The code was not tested. Run `gh run rerun <id>`; do not look for a bug and do not merge past it.
