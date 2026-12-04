# Pitfalls — Moor Cat

## Installing on a phone from the command line (2026-12-04)
The first install to a phone failed three times before it worked. Fix each cause in this order:
- **Developer Mode off.** `xcrun devicectl device info details --device <UDID>` shows
  `Developer Mode Status`. If it is `Disabled`, turn it on in Settings › Privacy & Security ›
  Developer Mode. The phone restarts and asks you to confirm.
- **New Apple Program License Agreement.** `xcodebuild` fails with `PLA Update available` and
  `No profiles for 'org.holdy.moorcat' were found`. The account holder must accept the agreement at
  developer.apple.com/account.
- **Phone not registered.** `-allowProvisioningUpdates` alone does not register a new device.
  Add `-allowProvisioningDeviceRegistration`:
  ```sh
  xcodebuild -project MoorCat.xcodeproj -scheme MoorCat -configuration Debug \
    -destination 'id=<UDID>' -derivedDataPath build/device \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
  xcrun devicectl device install app --device <UDID> \
    build/device/Build/Products/Debug-iphoneos/MoorCat.app
  ```
Candidate for a `make device` target.

## A "Save Password?" check passes only if Passwords is an AutoFill source (2026-12-04)
iOS offers to save to Passwords only when Passwords is on in Settings › General › AutoFill &
Passwords. With only a third-party manager on, no prompt appears whether the #6 fix works or not.
Turn Passwords on for the check.
