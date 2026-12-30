import XCTest

/// Steps shared by the live UI test and the App Store screenshot test.
extension XCTestCase {
    /// Taps Sign In. For an http:// server, the app first asks to confirm (#132).
    @MainActor
    func tapSignIn(server url: String, _ app: XCUIApplication) {
        app.buttons["sign-in-button"].tap()
        confirmUnencrypted(server: url, app)
    }

    @MainActor
    func confirmUnencrypted(server url: String, _ app: XCUIApplication) {
        guard url.lowercased().hasPrefix("http://") else { return }
        let alert = app.alerts["Sign in without encryption?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3), "warning before an http:// sign-in")
        attach("sign-in warning")
        alert.buttons["Sign In Anyway"].tap()
    }

    /// Pastes text into a field. Never type a token: the result bundle logs the first characters
    /// of typed text.
    @MainActor
    func paste(_ text: String, into field: XCUIElement, _ app: XCUIApplication) {
        UIPasteboard.general.string = text
        field.tap()
        field.press(forDuration: 1.2)
        let paste = app.menuItems["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 3), "paste menu on the field")
        paste.tap()
        UIPasteboard.general.string = ""
    }

    @MainActor
    func detail(_ identifier: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Taps the tab only when it isn't selected. A tap made while the app still comes back from the Home
    /// Screen can land somewhere else.
    @MainActor
    func selectTab(_ title: String, _ app: XCUIApplication) {
        let tab = app.tabBars.buttons[title]
        guard tab.exists else { return }
        let selected = NSPredicate(format: "isSelected == true")
        for _ in 0..<3 where !tab.isSelected {
            tab.tap()
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: tab)], timeout: 3)
        }
        XCTAssertTrue(tab.isSelected, "the \(title) tab is selected")
    }

    /// Goes back to the tab's first page. It stops at any page with the Settings button: that is a first
    /// page, and its first bar button can open Settings.
    @MainActor
    func backToRoot(_ title: String, _ app: XCUIApplication) {
        let root = app.navigationBars[title]
        let gear = app.navigationBars.buttons["settings-button"]
        for _ in 0..<5 where !root.exists && !gear.exists && app.navigationBars.buttons.firstMatch.exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(root.waitForExistence(timeout: 5), "back on the first page of \(title)")
    }

    @MainActor
    func setTimeline(_ on: Bool, _ app: XCUIApplication) {
        app.buttons["settings-button"].tap()
        let toggle = detail("timeline-toggle", app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 3), "Settings shows the Timeline toggle")
        // The sheet can still be settling, and iOS can drop a tap made then. Tap again while the
        // switch keeps its old value (#117).
        _ = toggle.waitForHittable(timeout: 3)
        let wanted = NSPredicate(format: "value == %@", on ? "1" : "0")
        for _ in 0..<3 where !wanted.evaluate(with: toggle) {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wanted, object: toggle)], timeout: 3)
        }
        XCTAssertTrue(wanted.evaluate(with: toggle),
                      "Timeline toggle \(on ? "on" : "off"): \(String(describing: toggle.value))")
        app.buttons["settings-done"].tap()
        XCTAssertTrue(app.navigationBars["Contacts"].waitForExistence(timeout: 3), "Done closes Settings")
    }

    /// The only place a test may type (`scripts/check-typetext.sh` fails the build otherwise).
    /// It refuses secure fields, so a token is never typed into the result bundle (#5).
    @MainActor
    func replaceText(in field: XCUIElement, with text: String) {
        guard field.elementType != .secureTextField else {
            XCTFail("Never type into a secure field: the result bundle logs typed text. Use paste.")
            return
        }
        // A plain tap can land the cursor mid-text, and the deletes below then leave a tail behind.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        let old = (field.value as? String) ?? ""
        if !old.isEmpty && old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    @MainActor
    func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension XCUIElement {
    /// True once the element can take a tap, false after the timeout.
    @MainActor
    func waitForHittable(timeout: TimeInterval) -> Bool {
        let hittable = NSPredicate(format: "isHittable == true")
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: self)], timeout: timeout) == .completed
    }
}
