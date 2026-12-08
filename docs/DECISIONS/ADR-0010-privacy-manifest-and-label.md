---
status: Accepted
date: 2026-12-08
deciders: Jason (accepted 2026-12-08); Claude (issue #27)
phase: —
---

# ADR-0010: Privacy manifest declares UserDefaults only, and the App Store label is "Data Not Collected"

## Context

App Store submission needs two privacy answers:

- A privacy manifest, `PrivacyInfo.xcprivacy`, in the app bundle. It declares tracking, collected
  data types, and a reason for each "required reason API" the app calls. Since 2024-05-01, App
  Store Connect does not accept an upload that calls such an API without a declared reason.
- The privacy label ("App Privacy" in App Store Connect). It says which data the developer
  collects.

Apple's current list (the `NSPrivacyAccessedAPIType` key reference, read 2026-12-08) has five
categories: file timestamp, system boot time, disk space, active keyboards and UserDefaults.
TN3183 (2024-12-17) lists the same five.

What Moor Cat calls, found by a search of `MoorCat/` and by the imported symbols (`nm -u`) of a
Release build, 2026-12-08:

- **UserDefaults:** yes. `@AppStorage("maps-app")` keeps the maps-app choice (#42) in the
  standard defaults. Only Moor Cat reads or writes it. There is no App Group.
- **File timestamp:** no. The app reads no creation or modification date and calls no `stat`
  or `getattrlist`. It sets `isExcludedFromBackup` on its sealed files. That writes an
  attribute; it reads no timestamp. The "Last updated" line in Settings comes from the
  snapshot's `fetchedAt`, not from a file date.
- **System boot time, disk space, active keyboards:** no.
- **Third-party code:** none. `project.yml` has no packages.

What leaves the device: requests to the Meerkat server that the user enters at sign-in, and
nothing else (GOALS: "It uses no third-party services and no analytics."). The developer runs
no server. The app has no analytics, crash-reporting or advertising SDK. A tap on an address,
phone number or email hands that value to another app (Maps, Waze, Google Maps, Messages,
FaceTime, Mail) through a URL, at the user's request.

Apple's definition (https://developer.apple.com/app-store/app-privacy-details/): "'Collect'
refers to transmitting data off the device in a way that allows you and/or your third-party
partners to access it for a period longer than what is necessary to service the transmitted
request in real time." "Third-party partners" are "analytics tools, advertising networks,
third-party SDKs, or other external vendors whose code you've added to your app." "Data that is
processed only on device is not 'collected'."

## Decision

The manifest declares `NSPrivacyTracking` false, no tracking domains, no collected data types,
and one required-reason API: `NSPrivacyAccessedAPICategoryUserDefaults` with reason `CA92.1`
("read and write information that is only accessible to the app itself").

The App Store label answer is **Data Not Collected**. The reason: the only data that leaves the
device goes to a server that the user runs. Neither the developer nor any third-party partner
can access it. The URL hand-offs to other apps go to apps the user chose, not to code in Moor
Cat. Apple has no statement about a server that the user operates. This answer is a reading of
Apple's wording, not an Apple ruling.

## Alternatives considered

- **A: declare "Contact Info" and "Other User Content" as collected, not linked to tracking.**
  Safe if App Review reads "collect" more widely. It would tell users that the developer gets
  their contacts, which is false, and it contradicts the goal of a client that talks only to
  the user's own server.
- **B: add `C617.1` (file timestamp) as a precaution.** Apple asks for reasons only for APIs the
  app calls. A declared reason with no call says something false about the app.

## Consequences

- **Positive:** uploads pass the required-reason check. The label matches what the app does.
- **Negative / trade-offs:** App Review may read "collect" more widely. If it does, the answer
  moves to alternative A.
- **Trigger to revisit:** any of these makes this ADR out of date:
  - a third-party package or SDK (it needs its own manifest, and it can make the app collect);
  - analytics, crash reporting, or any server the developer runs;
  - a call to a file timestamp, boot time, disk space or keyboard API;
  - an App Group, or UserDefaults shared with an extension (reason `1C8F.1`).
- The privacy policy URL that App Store Connect asks for belongs to #28. It should say that data
  goes only to the user's own Meerkat server.

## Confirmation

- `PrivacyManifestTests` checks that the app bundle holds the manifest with exactly these
  answers. It cannot see a new required-reason API call in the code. A reviewer checks for one
  when a change adds a package or touches files, time or defaults. Convention, not enforced.
- App Store Connect sends ITMS-91053 or ITMS-91055 by email if an upload calls an API with no
  declared reason, or declares a reason that is not valid.

## Links

- Issue: #27. Related: #28 (listing, privacy policy URL), #29 (submission).
- Related ADRs: ADR-0006 (export compliance).
