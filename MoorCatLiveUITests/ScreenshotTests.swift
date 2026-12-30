import XCTest

/// Takes the App Store screenshots (#117). `make screenshots` runs it on a new simulator, so the app
/// starts signed out with default settings. It needs the made-up data of `make seed-dev`: it opens
/// the contact Inés Park. `scripts/screenshots.sh` exports each attachment whose name starts with
/// two digits; the digits give the order in the App Store listing.
final class ScreenshotTests: XCTestCase {
    @MainActor
    func testAppStoreScreenshots() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make screenshots and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make screenshots and MEERKAT_TOKEN set.")

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        XCTAssertTrue(serverField.waitForExistence(timeout: 15), "sign-in form")
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)

        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 90), "contact list loaded")
        // One Timeline section reads better in the contact shots than separate notes and activities.
        setTimeline(true, app)
        // The first thumbnails arrive after the rows.
        sleep(3)
        attach("01-contacts")

        app.tabBars.buttons["Birthdays"].tap()
        sleep(2)
        attach("04-birthdays")
        app.tabBars.buttons["Reminders"].tap()
        sleep(2)
        attach("05-reminders")

        app.tabBars.buttons["Contacts"].tap()
        sleep(1)
        // After a tab switch, the search field can stay hidden until the list is pulled down.
        let search = app.searchFields.firstMatch
        for _ in 0..<3 where !search.exists {
            app.collectionViews.firstMatch.swipeDown()
            sleep(1)
        }
        // The full name: beside activities and notes, the results show only the first five contacts.
        replaceText(in: search, with: "Ines Park")
        sleep(2)
        attach("07-search")

        let ines = rows.matching(NSPredicate(format: "label CONTAINS %@", "Inés Park")).firstMatch
        XCTAssertTrue(ines.waitForExistence(timeout: 5), "Inés Park in the search results")
        ines.tap()
        sleep(3)
        attach("08-contact")
        let page = app.collectionViews.firstMatch
        let shots = [2: "02-relationships", 5: "09-activity", 7: "03-timeline"]
        for swipe in 1...7 {
            page.swipeUp(velocity: .slow)
            sleep(1)
            // Rows for empty fields move everything below them, so the shots would miss their sections.
            XCTAssertFalse(detail("detail-empty", app).exists, "Turn on Hide Empty Fields for this account first (#161).")
            if let name = shots[swipe] { attach(name) }
        }

        app.buttons["contact-edit"].tap()
        sleep(2)
        attach("06-edit")
    }
}
