# Pitfalls — Moor Cat

## An alert's Try Again runs after its binding has closed it (#124)
SwiftUI sets an alert's `isPresented` binding to false before a button's action runs. If the
binding's setter resets a writer's phase to idle, a `retry()` that requires a failed phase does
nothing. Make Try Again call the write again with the value it failed with, as
`ContactArchiver.set(_:)` does. Convention, not enforced.
