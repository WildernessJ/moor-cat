# Pitfalls — Moor Cat

- An unsigned simulator app gets no Keychain access (`errSecMissingEntitlement`, -34018). Run
  simulator tests ad hoc signed (`CODE_SIGN_IDENTITY=-`), not with `CODE_SIGNING_ALLOWED=NO`.
  `make test` does this.
- XCUITest records the first characters of typed text in the result bundle. Never type a token in
  a UI test; paste it from the pasteboard, as `MoorCatLiveUITests` does.
