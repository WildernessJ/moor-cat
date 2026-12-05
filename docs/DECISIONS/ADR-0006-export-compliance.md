---
status: Accepted
date: 2026-12-04
deciders: Jason (confirmed 2026-12-04); Claude (issue #19)
phase: —
---

# ADR-0006: Export compliance: no non-exempt encryption, and no App Store in France for now

## Context

App Store Connect asks about encryption on every upload, TestFlight included. If the
`ITSAppUsesNonExemptEncryption` key is missing, each build stays at "Missing Compliance" until
someone answers the questions by hand.

The app uses encryption in two places:

- HTTPS through `URLSession`. Apple states that this is exempt from documentation.
- CryptoKit AES-GCM for the offline snapshot (ADR-0003) and the photo cache (ADR-0005). This
  protects the user's own data at rest on the device.

Apple's documentation table has three cases: encryption "limited to that within the Apple
operating system" (no documents), "an industry standard algorithm, not provided within the
Apple operating system" (a French encryption declaration, only for the App Store in France),
and proprietary algorithms (CCATS and the French declaration). No Apple statement found says
which case CryptoKit is. CryptoKit is an Apple system framework, so the first case is the
likely reading. That reading is inferred, not stated by Apple.

Research for #19, 2026-12-04, read Apple's App Store Connect help ("Overview of export
compliance", "Export compliance documentation for encryption", "Provide export compliance
information for beta builds"), the `ITSAppUsesNonExemptEncryption` key reference, and
15 CFR 740.17 on eCFR (current as of 2026-12-03).

## Decision

The app sets `ITSAppUsesNonExemptEncryption` to `NO`, through
`INFOPLIST_KEY_ITSAppUsesNonExemptEncryption` in `project.yml`. The App Store listing excludes
France until one of these is done: Apple confirms that CryptoKit is encryption within the
operating system, or Jason files the French declaration and the key changes to `YES` with the
code that Apple issues.

The app files no annual self-classification report with BIS. The reason is the text of
15 CFR 740.17:

- The introduction says that items exported under paragraph (b)(1) are "excluded from paragraph
  (e) reporting requirements", and that the part 762 recordkeeping rules apply.
- Paragraph (e)(3) limits the annual report to "'mass market' encryption components and
  'executable software'" and to items that stay in 5A002, 5B002 or 5D002.
- The note to (e)(3) defines 'executable software' as software "from an existing hardware
  component" that "does not include complete binary images of the 'software' running on an end
  item."

Moor Cat is a complete, free, mass-market end-user app. It is not a component and not
'executable software'. BIS's guidance pages still say that a (b)(1) export needs the report.
The regulation text governs, and Jason accepted it on 2026-12-04. This is a reading of the
regulation, not legal advice.

## Alternatives considered

- **A: `NO`, with France included.** No cost now. If CryptoKit is "standard encryption not
  provided within the operating system", a required French declaration is missing.
- **B: `YES`, with the French declaration filed.** Correct under both readings. Apple reviews
  the documents before it issues a code, and every build needs that code. A forum report from
  October 2026 says a French review was still open after three weeks.
- **C: no key.** Someone answers the questions by hand for each build.
- **D: file the BIS report each year anyway.** No uncertainty, but a yearly task that the
  regulation does not require.

## Consequences

- **Positive:** uploads go through with no encryption questions. No document reviews block
  TestFlight or release.
- **Negative / trade-offs:** no App Store sales in France until the CryptoKit question is
  settled. The decision depends on a reading that Apple has not confirmed.
- **Records:** this ADR and each build's `project.yml` are the part 762 records.
- **Trigger to revisit:** any new encryption that is not in the operating system (a
  third-party crypto library, a custom protocol, end-to-end encryption), or a plan to sell in
  France.

## Confirmation

- The built app's `Info.plist` holds `ITSAppUsesNonExemptEncryption = false`. Checked with
  `PlistBuddy` on the `make build` output, 2026-12-04.
- App Store Connect shows no "Missing Compliance" status on the first TestFlight build (#18).
- France stays out of the App Store availability list until this ADR is superseded (#28,
  #29). This is a convention, not enforced: App Store Connect allows anyone with access to add
  France.

## Links

- Issue: #19. Related: #18 (first TestFlight build), #28 and #29 (listing and submission).
- Related ADRs: ADR-0003 (sealed offline snapshot), ADR-0005 (sealed photo cache).
