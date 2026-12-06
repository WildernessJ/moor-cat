# Pitfalls — Moor Cat

- **`ViewThatFits` with text (PR #55).** Text that can wrap always "fits", so the first choice
  wins and words break at large sizes. `fixedSize` on that choice hid the text on the phone. Use
  `dynamicTypeSize.isAccessibilitySize` with `AnyLayout`. To see a layout change before it goes
  to the phone, render the view with `ImageRenderer` in a scratch unit test at both sizes.
