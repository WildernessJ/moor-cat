# Pitfalls — Moor Cat

## A confirmation dialog for a list row goes on the row, not on the List (2026-12-24)

On iOS 26 and later, `confirmationDialog` draws an arrow at the view that it is attached to. On the
`List`, the arrow pointed at a different row (#158). Attach the dialog to the row, as
`ReminderCompletionRow` does.
