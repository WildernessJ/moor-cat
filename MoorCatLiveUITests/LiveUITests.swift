import XCTest

final class LiveUITests: XCTestCase {
    @MainActor
    func testSignInSearchAndOpenFamily() throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")

        let app = XCUIApplication()
        app.launch()

        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        // Pasted, not typed: the result bundle logs the first characters of typed text.
        UIPasteboard.general.string = token
        let tokenField = app.secureTextFields["token-field"]
        tokenField.tap()
        tokenField.press(forDuration: 1.2)
        let paste = app.menuItems["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 3), "paste menu on the token field")
        paste.tap()
        UIPasteboard.general.string = ""
        attach("1 sign-in form")
        app.buttons["sign-in-button"].tap()

        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        let signInError = app.staticTexts["sign-in-error"]
        let deadline = Date.now.addingTimeInterval(60)
        while !rows.firstMatch.exists && !signInError.exists && Date.now < deadline {
            _ = rows.firstMatch.waitForExistence(timeout: 1)
        }
        if signInError.exists {
            attach("sign-in failed")
            XCTFail("Sign-in failed: \(signInError.label)")
            return
        }
        XCTAssertTrue(rows.firstMatch.exists, "contact list loaded")
        attach("2 contact list")

        let term = env["MEERKAT_SEARCH"] ?? String(rows.firstMatch.label.split(separator: " ").first ?? "")
        let search = app.searchFields.firstMatch
        search.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 2) { search.tap() }
        search.typeText(term + "\n")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "search finds a contact")
        attach("3 search results")

        var opened = openFirstContactWithRelationships(app, rows: rows)
        if !opened && env["MEERKAT_SEARCH"] == nil {
            search.buttons["Clear text"].tap()
            opened = openFirstContactWithRelationships(app, rows: rows)
        }
        XCTAssertTrue(opened, "a contact with relationships; set MEERKAT_SEARCH to pick one")
        guard opened else { return }
        attach("4 contact page")

        let linked = app.descendants(matching: .any).matching(identifier: "tie-row-linked").firstMatch
        if linked.exists {
            let title = app.navigationBars.firstMatch.identifier
            linked.tap()
            XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 2))
            XCTAssertNotEqual(app.navigationBars.firstMatch.identifier, title, "opened the related contact")
            attach("5 related contact")
        }

        signOut(app)
        XCTAssertTrue(serverField.waitForExistence(timeout: 5), "signed out at the end")
    }

    @MainActor
    private func openFirstContactWithRelationships(_ app: XCUIApplication, rows: XCUIElementQuery) -> Bool {
        let ties = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tie-row'"))
        for index in 0..<min(rows.count, 12) {
            rows.element(boundBy: index).tap()
            if ties.firstMatch.waitForExistence(timeout: 2) { return true }
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists { back.tap() }
        }
        return false
    }

    @MainActor
    private func signOut(_ app: XCUIApplication) {
        let menu = app.buttons["account-menu"]
        while !menu.exists && app.navigationBars.buttons.firstMatch.exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        // An active search hides the navigation bar, and the account menu with it.
        let closeSearch = app.buttons["close"]
        if !menu.exists && closeSearch.exists { closeSearch.tap() }
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "account menu visible")
        menu.tap()
        app.buttons["sign-out-button"].tap()
    }

    @MainActor
    private func replaceText(in field: XCUIElement, with text: String) {
        // A plain tap can land the cursor mid-text, and the deletes below then leave a tail behind.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        let old = (field.value as? String) ?? ""
        if !old.isEmpty && old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    @MainActor
    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
