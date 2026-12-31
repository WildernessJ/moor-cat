# Pitfalls — Moor Cat

## A `List` with a selection binding stops its row links from opening
With `List(selection:)` always bound, a tap on a `NavigationLink` row selects it and opens nothing. Pass the
binding only while the user selects, as `ContactListView` does (#195).

## `gh run list` without `--workflow` can give the wrong run
"Rerun without runner" also makes a run on the branch or on `main`. GitHub skips it, and `gh run watch
--exit-status` on it exits 1, which looks like a failed test. Use `gh run list --workflow test.yml --branch <branch>`.
