# Pitfalls — Moor Cat

## The App Store screenshot test is not in the repo
The screenshots in `build/AppStoreShots/` come from a scratch UI test, `testAppStoreScreenshots`,
that was never committed. On 2026-12-13 it was rebuilt by replaying the 2026-12-12 session's edits
from the conversation log. To retake the screenshots: run that test on a new iPhone 17 Pro Max
simulator (1320×2868) against the dev server, with `simctl status_bar ... override --time 9:41`
and a full battery. Then export the attachments with `xcresulttool` and copy shots 01 to 09.
Triage: commit the test (for example, a `MoorCatScreenshots` scheme), or accept the replay.
