import XCTest

/// The real round trip (#143): the app writes the digest, the widget extension reads it, and a tap on
/// the Home Screen opens the right place. A URL can't be sent from outside, since no scheme is
/// registered. It changes nothing on the server. The two widgets stay on the simulator's Home
/// Screen, and the next run uses them again.
final class WidgetUITests: XCTestCase {
    @MainActor private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    @MainActor private var app: XCUIApplication { XCUIApplication() }

    /// "Moor Cat Dev" in a Debug build.
    private let appName = "Moor Cat Dev"
    private let tabs = ["reminders", "birthdays", "activities", "journal"]

    @MainActor
    func testWidgetsShowTheAppsDataAndOpenIt() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        app.launch()
        signIn(server: url, token: token)

        // What the widgets must show and open, as the app has it.
        tabButton("Birthdays").tap()
        let first = element("birthday-row")
        XCTAssertTrue(first.waitForExistence(timeout: 10), "a birthday on the Birthdays tab")
        let birthday = first.staticTexts.firstMatch.exists ? first.staticTexts.firstMatch.label : first.label
        first.tap()
        let contact = pageTitle(not: "Birthdays")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let badge = (tabButton("Reminders").value as? String ?? "").filter(\.isNumber)
        XCTAssertFalse(badge.isEmpty, "the seeded account has reminders due")

        addWidgets()
        XCTAssertTrue(birthdayLink.waitForExistence(timeout: 15), "the Birthdays widget shows a contact")
        XCTAssertTrue(birthday.hasPrefix(birthdayLink.label.components(separatedBy: ", ")[0]),
                      "widget: \(birthdayLink.label), app: \(birthday)")
        XCTAssertTrue(remindersHeader.waitForExistence(timeout: 15), "the Reminders widget shows its count")
        XCTAssertEqual(remindersHeader.label, "Reminders, \(badge) due")
        attach("w1 widgets")

        // Warm. Settings is open the first time.
        app.activate()
        openSettings()
        tapWidget(birthdayLink)
        expectPage(contact, "warm, from Settings")
        XCTAssertFalse(app.navigationBars["Settings"].exists, "the link closed Settings")
        XCTAssertTrue(tabButton("Contacts").isSelected)
        tapWidget(birthdayLink)
        expectPage(contact, "warm, the same contact again")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Contacts"].waitForExistence(timeout: 5), "one page, not two")
        tapWidget(remindersHeader)
        expectTab("Reminders", "warm")
        tapWidget(birthdaysHeader)
        expectTab("Birthdays", "warm")

        // Cold: the app starts on the tab it had last, before it has any contacts.
        app.terminate()
        tapWidget(birthdayLink)
        expectPage(contact, "cold")
        attach("w2 contact page after a cold start")
        app.terminate()
        tapWidget(remindersHeader)
        expectTab("Reminders", "cold")

        // An editor that is open keeps what was typed; the contact waits below it.
        tabButton("Contacts").tap()
        app.buttons["contact-add"].tap()
        let field = element("contact-editor-first-name")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        replaceText(in: field, with: "Draft")
        tapWidget(birthdayLink)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the editor stays open")
        XCTAssertEqual(field.value as? String, "Draft")
        attach("w3 the editor keeps its draft")
        app.buttons["Cancel"].tap()
        expectPage(contact, "below the editor")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Hidden tabs fall back to Contacts. With none left there is no tab bar.
        showTabs(false)
        defer { app.activate(); showTabs(true) }
        XCTAssertFalse(app.tabBars.firstMatch.exists, "Contacts only: no tab bar")
        tapWidget(remindersHeader)
        XCTAssertTrue(app.navigationBars["Contacts"].waitForExistence(timeout: 5), "a hidden tab opens Contacts")
        tapWidget(birthdayLink)
        expectPage(contact, "no tab bar")
        app.terminate()
        tapWidget(birthdayLink)
        expectPage(contact, "no tab bar, cold")
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    @MainActor
    func testWidgetsShowNothingAfterSignOut() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        app.launch()
        signIn(server: url, token: token)
        addWidgets()
        XCTAssertTrue(birthdayLink.waitForExistence(timeout: 15))

        app.activate()
        signOut()
        XCTAssertTrue(showWidgets())
        let notices = springboard.staticTexts.matching(NSPredicate(format: "label == %@", "Open Moor Cat"))
        XCTAssertTrue(notices.firstMatch.waitForExistence(timeout: 15), "the widgets drop the account's data")
        XCTAssertTrue(remindersHeader.waitForNonExistence(timeout: 15), "no count after sign-out")
        XCTAssertTrue(birthdayLink.waitForNonExistence(timeout: 15), "no contact after sign-out")
        attach("w4 widgets after sign-out")
        tapWidget(notices.firstMatch)
        XCTAssertTrue(app.textFields["server-field"].waitForExistence(timeout: 10), "a signed-out app stays at sign-in")
    }

    // MARK: Widgets

    @MainActor private var birthdayLink: XCUIElement {
        springboard.links.matching(NSPredicate(format: "label CONTAINS ', Today' OR label CONTAINS ', Tomorrow' OR label CONTAINS ', turns '")).firstMatch
    }
    @MainActor private var birthdaysHeader: XCUIElement { springboard.links["Birthdays"].firstMatch }
    @MainActor private var remindersHeader: XCUIElement {
        springboard.links.matching(NSPredicate(format: "label MATCHES %@", "Reminders, \\d+ due")).firstMatch
    }

    @MainActor private func tapWidget(_ element: XCUIElement) {
        XCTAssertTrue(showWidgets(), "the widgets on the Home Screen")
        XCTAssertTrue(element.waitForHittable(timeout: 10), "\(element) on the Home Screen")
        element.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "the tap opened the app")
    }

    /// Goes to the Home Screen page that holds the widgets, or to the first page when none does.
    @MainActor private func showWidgets() -> Bool {
        if app.state == .runningForeground {
            XCUIDevice.shared.press(.home)
            _ = app.wait(for: .runningBackground, timeout: 3)
        }
        if birthdaysHeader.waitForHittable(timeout: 3) { return true }
        XCUIDevice.shared.press(.home)
        for _ in 0..<4 {
            if birthdaysHeader.waitForHittable(timeout: 2) { return true }
            springboard.swipeLeft()
        }
        XCUIDevice.shared.press(.home)
        return false
    }

    @MainActor private func addWidgets() {
        guard !showWidgets() else { return }
        // The gallery's pages: Birthdays small and medium, then Reminders small and medium.
        addWidget(page: 1)
        addWidget(page: 3)
        XCTAssertTrue(birthdaysHeader.waitForHittable(timeout: 15), "the Birthdays widget on the Home Screen")
    }

    @MainActor private func addWidget(page: Int) {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2)
        springboard.buttons["Edit"].tap()
        springboard.buttons["Add Widget"].tap()
        let search = springboard.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the widget gallery")
        replaceText(in: search, with: appName)
        let cell = springboard.cells[appName]
        XCTAssertTrue(cell.waitForExistence(timeout: 60), "\(appName) in the widget gallery (a new simulator lists it only after a few minutes)")
        cell.tap()
        let add = springboard.buttons.matching(NSPredicate(format: "label ENDSWITH %@", " Add Widget")).firstMatch
        XCTAssertTrue(add.waitForHittable(timeout: 10), "the widget's page in the gallery")
        for _ in 0..<page {
            springboard.swipeLeft()
            _ = add.waitForHittable(timeout: 3)
        }
        attach("w0 gallery page \(page)")
        add.tap()
        let done = springboard.buttons["Done"]
        XCTAssertTrue(done.waitForHittable(timeout: 10), "back on the Home Screen")
        done.tap()
    }

    // MARK: App

    @MainActor private func element(_ identifier: String) -> XCUIElement { detail(identifier, app) }
    @MainActor private func tabButton(_ title: String) -> XCUIElement { app.tabBars.buttons[title] }

    @MainActor private func signIn(server url: String, token: String) {
        let serverField = app.textFields["server-field"]
        if serverField.waitForExistence(timeout: 5) {
            replaceText(in: serverField, with: url)
            app.buttons["sign-in-method-button"].tap()
            paste(token, into: app.secureTextFields["token-field"], app)
            tapSignIn(server: url, app)
        } else {
            // A relaunch restores the tab it had last.
            tabButton("Contacts").tap()
        }
        XCTAssertTrue(element("contact-row").waitForExistence(timeout: 60), "contact list loaded")
        _ = tabButton("Birthdays").waitForExistence(timeout: 5)
    }

    @MainActor private func signOut() {
        if tabButton("Contacts").exists { tabButton("Contacts").tap() }
        while !app.navigationBars["Contacts"].exists && app.navigationBars.buttons.firstMatch.exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        openSettings()
        element("sign-out-button").tap()
        XCTAssertTrue(app.textFields["server-field"].waitForExistence(timeout: 5), "sign-in form after sign-out")
    }

    @MainActor private func openSettings() {
        let gear = app.navigationBars.buttons["settings-button"]
        XCTAssertTrue(gear.waitForHittable(timeout: 5), "the Settings button")
        gear.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "Settings open")
    }

    /// Switches all four optional tabs from the Contacts list.
    @MainActor private func showTabs(_ on: Bool) {
        openSettings()
        for tab in tabs {
            let toggle = element("show-\(tab)-tab")
            for _ in 0..<6 where !toggle.isHittable { app.swipeUp() }
            let wanted = NSPredicate(format: "value == %@", on ? "1" : "0")
            for _ in 0..<3 where !wanted.evaluate(with: toggle) {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
                _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wanted, object: toggle)], timeout: 3)
            }
            XCTAssertTrue(wanted.evaluate(with: toggle), "\(tab) tab \(on ? "on" : "off")")
        }
        app.buttons["settings-done"].tap()
        XCTAssertTrue(app.navigationBars["Contacts"].waitForExistence(timeout: 5), "Done closes Settings")
    }

    @MainActor private func pageTitle(not list: String) -> String {
        let page = app.navigationBars.matching(NSPredicate(format: "identifier != %@", list)).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5), "a contact page")
        return page.identifier
    }

    @MainActor private func expectPage(_ title: String, _ when: String) {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 20), "\(when): the page of \(title)")
        XCTAssertTrue(app.buttons["contact-edit"].waitForExistence(timeout: 20), "\(when): the page has its contact")
    }

    @MainActor private func expectTab(_ title: String, _ when: String) {
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 20), "\(when): the \(title) list")
        XCTAssertTrue(tabButton(title).isSelected, "\(when): the \(title) tab")
    }
}
