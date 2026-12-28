# Pitfalls — Moor Cat

- **A pushed view with a search field must end the search before it calls `dismiss()`.** Bind
  `searchable(isPresented:)` and set it to false first, as `ParticipantPicker` does. Without this, the
  search bar and the keyboard stay on the screen below and hide its toolbar (#85, 2026-12-28).
- **A menu in a `Form` moves the form back to the field that has the keyboard when the menu closes.** Use
  `.scrollDismissesKeyboard(.immediately)`, as `ContactEditorSheet` does. The other editors do not have it
  and were not checked (#85, 2026-12-28).
