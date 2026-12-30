# Pitfalls — Moor Cat

## A UI test that finds a date row by its identifier can tap the label, not the menu
SwiftUI copies the identifier of `PeriodDateRows` and `PartialDateRows` to the title text and to each menu.
`descendants(matching: .any).matching(identifier:).firstMatch` is then the title, and a tap on it does nothing.
Use `app.buttons.matching(identifier:).firstMatch`, as `testEditorMenusKeepTheirPlace` does (#176).
