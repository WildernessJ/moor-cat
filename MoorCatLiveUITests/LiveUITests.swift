import XCTest

final class LiveUITests: XCTestCase {
    @MainActor
    func testSignInAndOpenFamily() throws {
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
        let method = app.buttons["sign-in-method-button"]
        method.tap()
        let tokenField = app.secureTextFields["token-field"]
        paste(token, into: tokenField, app)
        attach("1 sign-in form")
        tapSignIn(server: url, app)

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
        // AutoFill must not offer to save the API token as a password (#6). The prompt appears
        // a moment after the contact list, and it takes the next taps.
        let savePrompt = app.sheets.staticTexts["Save Password?"]
        XCTAssertFalse(savePrompt.waitForExistence(timeout: 4), "no Save Password prompt after sign-in")
        attach("2 contact list")
        XCTAssertTrue(rows.firstMatch.isHittable, "contact rows accept taps")

        let linked = app.descendants(matching: .any).matching(identifier: "tie-row-linked").firstMatch
        // Scrolls: with empty fields shown, the relationships can start below the screen (#161).
        let opened = openContact(app, rows: rows, showing: linked)
        XCTAssertTrue(opened, "a contact with a linked relative among the first rows")
        guard opened else { return }
        attach("3 contact page")

        let title = app.navigationBars.firstMatch.identifier
        linked.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 2))
        XCTAssertNotEqual(app.navigationBars.firstMatch.identifier, title, "opened the related contact")
        attach("4 related contact")

        // #12: phones, emails, addresses and websites open their apps; every row copies.
        backToList(app)
        let website = detail("detail-website", app)
        let fields = openContactWithLinks(app, rows: rows, website: website)
        XCTAssertTrue(fields, "a contact with a phone, an email, an address and a website")
        if fields {
            attach("5 contact fields")
            app.collectionViews.firstMatch.swipeUp()
            attach("6 contact fields, scrolled")
            app.collectionViews.firstMatch.swipeDown()
            // #36: a phone row's menu offers Message and FaceTime beside Copy.
            let phone = detail("detail-call", app)
            scrollTo(phone, app)
            phone.press(forDuration: 1.2)
            XCTAssertTrue(app.buttons["Message"].waitForExistence(timeout: 3), "Message in the phone row's menu")
            XCTAssertTrue(app.buttons["FaceTime"].exists, "FaceTime in the phone row's menu")
            attach("6b phone menu")
            app.buttons["Copy"].tap()
            scrollTo(website, app)
            XCTAssertTrue(website.isHittable, "website row on screen")
            website.press(forDuration: 1.2)
            XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: 3), "Copy in the row's context menu")
            attach("7 copy menu")
            app.buttons["Copy"].tap()
            website.tap()
            let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
            XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15), "the website opened in Safari")
            XCTAssertTrue(safari.webViews.firstMatch.waitForExistence(timeout: 15), "Safari shows the page")
            attach("8 website in Safari")
            app.activate()
            // The addresses are above the website row, and scrollTo only goes down. A row under the
            // status bar can still count as hittable, but a tap there scrolls the page to its top
            // (#148).
            let address = detail("detail-map", app)
            app.collectionViews.firstMatch.swipeDown()
            scrollTo(address, app)
            address.tap()
            let maps = XCUIApplication(bundleIdentifier: "com.apple.Maps")
            XCTAssertTrue(maps.wait(for: .runningForeground, timeout: 15), "the address opened in Maps")
            XCTAssertTrue(maps.maps.firstMatch.waitForExistence(timeout: 15), "Maps shows a map")
            attach("9 address in Maps")
            app.activate()
        }

        backToList(app)
        let currentJob = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", " – Current")).firstMatch
        let jobs = openContact(app, rows: rows, showing: currentJob)
        XCTAssertTrue(jobs, "a contact with a current job")
        if jobs {
            XCTAssertTrue(currentJob.isHittable, "current job row on screen")
            attach("10 employment history")
        }

        // #15: notes newest first under their day, and a note near Meerkat's 5,000-character limit
        // reads to its end.
        backToList(app)
        let longNote = app.descendants(matching: .any).matching(identifier: "detail-text")
            .matching(NSPredicate(format: "label MATCHES %@", "(?s).{4000,}")).firstMatch
        let notes = openContactByLabel(app, rows: rows, showing: longNote)
        XCTAssertTrue(notes, "a contact with a note over 4,000 characters")
        if notes {
            let header = app.staticTexts["Notes"]
            for _ in 0..<6 where !header.isHittable { app.collectionViews.firstMatch.swipeDown() }
            XCTAssertTrue(header.isHittable, "Notes header on screen")
            attach("11 notes")
            let window = app.windows.firstMatch.frame
            // The List drops rows that scroll away, so the row may not exist until it comes back.
            func endOnScreen() -> Bool { longNote.exists && longNote.frame.maxY < window.maxY - 40 }
            for _ in 0..<15 where !endOnScreen() { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
            XCTAssertTrue(endOnScreen(), "the long note's end on screen")
            attach("11b long note, end")
        }

        // #16: an activity lists the other participants, and a tap on one opens that contact.
        backToList(app)
        let participant = detail("activity-participant", app)
        let activities = openContactByLabel(app, rows: rows, showing: participant)
        XCTAssertTrue(activities, "a contact with an activity shared with another contact")
        if activities {
            for _ in 0..<4 where !participant.isHittable { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
            XCTAssertTrue(participant.isHittable, "participant row on screen")
            // Swipes leave the row at the bottom edge; a short drag inside the list brings the activity
            // above it into view. A drag that starts at the edge opens the app switcher instead.
            let list = app.collectionViews.firstMatch
            if participant.frame.minY > app.windows.firstMatch.frame.height * 0.6 {
                let target = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
                list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).press(forDuration: 0.1, thenDragTo: target)
            }
            XCTAssertTrue(participant.isHittable, "participant row still on screen")
            XCTAssertTrue(detail("activity-row", app).exists, "activity row built")
            attach("12 activities")
            let name = participant.label
            participant.tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 3), "opened \(name)")
            attach("12b participant")
        }

        // #47: the Timeline setting shows a contact's notes and activities in one list under one
        // header. It goes back off, so the next run starts from the default.
        backToList(app)
        setTimeline(true, app)
        let timelineNote = app.descendants(matching: .any).matching(identifier: "detail-text")
            .matching(NSPredicate(format: "label MATCHES %@", "(?s)[A-Z][a-z]+ \\d{1,2}, \\d{4}, .*")).firstMatch
        let mixed = openContactByLabel(app, rows: rows, showing: detail("activity-row", app), timelineNote)
        XCTAssertTrue(mixed, "a contact with both notes and activities")
        if mixed {
            XCTAssertFalse(app.collectionViews.firstMatch.staticTexts["Activities"].exists,
                           "no Activities header in the timeline")
            // With editing on, Add Note and Add Activity end the timeline with no header (#77, #79).
            let notesHeader = app.staticTexts["Notes"]
            XCTAssertTrue(!notesHeader.exists || timelineNote.frame.maxY < notesHeader.frame.minY,
                          "no note under a Notes header in the timeline")
            let header = app.staticTexts["Timeline"]
            for _ in 0..<6 where !header.isHittable { app.collectionViews.firstMatch.swipeDown() }
            XCTAssertTrue(header.isHittable, "Timeline header on screen")
            attach("12c timeline")
        }
        backToList(app)
        setTimeline(false, app)

        // #17 and #21: the Reminders tab lists every contact's reminders, an overdue one first and
        // marked in words, and a tap opens the contact page with its reminders.
        backToList(app)
        app.tabBars.buttons["Reminders"].tap()
        let agendaOverdue = detail("agenda-overdue", app)
        XCTAssertTrue(agendaOverdue.waitForExistence(timeout: 5), "an overdue reminder on the Reminders tab")
        if agendaOverdue.exists {
            XCTAssertTrue(agendaOverdue.label.contains("Overdue"), "overdue said in words: \(agendaOverdue.label)")
            XCTAssertTrue(app.staticTexts["Overdue"].exists, "Overdue header")
            attach("13 reminders tab")
            agendaOverdue.tap()
            let overdue = detail("reminder-overdue", app)
            _ = app.navigationBars.firstMatch.waitForExistence(timeout: 2)
            for _ in 0..<8 where !overdue.exists { app.collectionViews.firstMatch.swipeUp() }
            for _ in 0..<4 where !overdue.isHittable { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
            XCTAssertTrue(overdue.isHittable, "overdue reminder on the contact page")
            XCTAssertTrue(overdue.label.contains("Overdue"), "overdue said in words: \(overdue.label)")
            XCTAssertTrue(app.staticTexts["Reminders"].exists, "Reminders header built")
            attach("13b overdue reminder")
        }
        backToRoot("Reminders", app)
        let upcoming = app.descendants(matching: .any).matching(identifier: "agenda-row")
            .matching(NSPredicate(format: "label MATCHES %@", "(?s).*(Weekly|Monthly|Quarterly|Every 6 months|Yearly)$"))
            .firstMatch
        let tabBar = app.tabBars.firstMatch
        func reachable(_ row: XCUIElement) -> Bool { row.exists && row.isHittable && !row.frame.intersects(tabBar.frame) }
        for _ in 0..<15 where !reachable(upcoming) { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(reachable(upcoming), "a repeating reminder still to come on the Reminders tab")
        if reachable(upcoming) {
            XCTAssertFalse(upcoming.label.contains("Overdue"), "upcoming not marked: \(upcoming.label)")
            // The row's Copy menu still opens inside the NavigationLink.
            upcoming.press(forDuration: 1.2)
            XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: 3), "Copy in the reminder's context menu")
            attach("13c reminder menu on the reminders tab")
            app.buttons["Copy"].tap()
            upcoming.tap()
            let row = detail("reminder-row", app)
            _ = app.navigationBars.firstMatch.waitForExistence(timeout: 2)
            for _ in 0..<8 where !row.exists { app.collectionViews.firstMatch.swipeUp() }
            XCTAssertTrue(row.exists, "the upcoming reminder opened a contact page with a reminder")
            attach("13d upcoming reminder")
        }
        backToRoot("Reminders", app)
        app.tabBars.buttons["Contacts"].tap()

        // #14: the contact page swaps the thumbnail for the full photo.
        backToList(app)
        let photo = detail("contact-photo-full", app)
        let photoShown = openFirstContact(app, rows: rows, showing: photo)
        XCTAssertTrue(photoShown, "a contact with a full photo among the first rows")
        if photoShown { attach("14 full photo") }

        // #20: the Birthdays tab lists birthdays, and a tap opens a contact page.
        backToList(app)
        app.tabBars.buttons["Birthdays"].tap()
        let birthday = detail("birthday-row", app)
        XCTAssertTrue(birthday.waitForExistence(timeout: 5), "a birthday on the Birthdays tab")
        if birthday.exists {
            attach("14b birthdays")
            birthday.tap()
            XCTAssertTrue(app.staticTexts["Relationships"].waitForExistence(timeout: 3), "the birthday opened a contact page")
            XCTAssertFalse(app.navigationBars["Birthdays"].exists, "left the Birthdays list")
            attach("14c birthday contact")
            backToRoot("Birthdays", app)
        }
        app.tabBars.buttons["Contacts"].tap()

        // #157: the Activities tab lists every activity, and a tap opens the whole activity.
        app.tabBars.buttons["Activities"].tap()
        let activity = detail("activity-list-row", app)
        XCTAssertTrue(activity.waitForExistence(timeout: 5), "an activity on the Activities tab")
        if activity.exists {
            attach("14d activities tab")
            activity.tap()
            XCTAssertTrue(detail("activity-row", app).waitForExistence(timeout: 3), "the activity opened on its own page")
            XCTAssertFalse(app.navigationBars["Activities"].exists, "left the Activities list")
            backToRoot("Activities", app)
        }
        app.tabBars.buttons["Contacts"].tap()

        // #23: the Journal tab lists the notes with no contact, and a tap opens the whole note.
        let journalTab = app.tabBars.buttons["Journal"]
        XCTAssertTrue(journalTab.exists, "Journal tab on an account with journal notes")
        if journalTab.exists {
            journalTab.tap()
            let entry = detail("journal-row", app)
            XCTAssertTrue(entry.waitForExistence(timeout: 5), "a note on the Journal tab")
            if entry.exists {
                attach("18 journal")
                entry.tap()
                let note = detail("journal-note", app)
                XCTAssertTrue(note.waitForExistence(timeout: 3), "the note opened on its own page")
                XCTAssertFalse(app.navigationBars["Journal"].exists, "left the Journal list")
                attach("18b journal note")
                backToRoot("Journal", app)
            }
            app.tabBars.buttons["Contacts"].tap()
        }

        // #22: the circle filter narrows the list to one circle, and the title says which.
        let filter = app.buttons["contact-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5), "circle filter on a directory with circles")
        if filter.exists {
            filter.tap()
            let all = app.buttons["All Contacts"]
            XCTAssertTrue(all.waitForExistence(timeout: 3), "the filter menu opened")
            attach("16 circle menu")
            let option = firstCircle(under: all, app)
            XCTAssertNotNil(option, "the filter menu lists a circle")
            guard let option else { return }
            let circle = option.label
            option.tap()
            XCTAssertTrue(app.navigationBars.staticTexts[circle].waitForExistence(timeout: 3),
                          "the title names the chosen circle")
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 3), "the circle has members")
            attach("17 one circle")
            // #66: a member's contact page names the circle in its header.
            rows.firstMatch.tap()
            let circles = detail("contact-circles", app)
            XCTAssertTrue(circles.waitForExistence(timeout: 3), "the contact page shows circles")
            XCTAssertTrue(circles.label.contains(circle), "the header names \(circle): \(circles.label)")
            attach("17b contact circles")
            backToList(app)
            filter.tap()
            if all.waitForExistence(timeout: 3) { all.tap() }
            XCTAssertFalse(app.navigationBars.staticTexts[circle].waitForExistence(timeout: 2),
                           "All Contacts clears the filter")
        }

        // #160: the list sorts by newest contact, keeps the order after a relaunch, and goes back.
        backToList(app)
        func choose(_ sort: String, over current: String) {
            filter.tap()
            let submenu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sort By'")).firstMatch
            XCTAssertTrue(submenu.waitForExistence(timeout: 3), "Sort By in the filter menu")
            attach("17c sort menu, \(current)")
            submenu.tap()
            let choice = app.buttons[sort]
            XCTAssertTrue(choice.waitForExistence(timeout: 3), "\(sort) in the Sort By menu")
            attach("17d sort choices, \(current)")
            choice.tap()
        }
        // A tap on the selected tab scrolls to the top. The first row is the first contact only there,
        // and a new sort order keeps the scroll position.
        app.tabBars.buttons["Contacts"].tap()
        XCTAssertTrue(rows.firstMatch.waitForHittable(timeout: 5), "the list is back at the top")
        let byName = rows.firstMatch.label
        choose("Recently Added", over: "Name A–Z")
        let changed = NSPredicate(format: "label != %@", byName)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: rows.firstMatch)], timeout: 5),
                       .completed, "the newest contact is first")
        let newest = rows.firstMatch.label
        attach("17e recently added")
        app.terminate()
        app.launch()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the list after a relaunch")
        XCTAssertEqual(rows.firstMatch.label, newest, "the order survives a relaunch")
        choose("Name A–Z", over: "Recently Added")
        let sortedBack = NSPredicate(format: "label == %@", byName)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: sortedBack, object: rows.firstMatch)], timeout: 5),
                       .completed, "back to the order by name")

        // #42: Settings offers the maps apps on the phone; the simulator has only Apple Maps.
        backToList(app)
        app.buttons["settings-button"].tap()
        let mapsPicker = detail("maps-app-picker", app)
        XCTAssertTrue(mapsPicker.waitForExistence(timeout: 3), "Settings shows the maps picker")
        XCTAssertEqual(app.descendants(matching: .any)["server-not-encrypted"].exists, url.lowercased().hasPrefix("http://"),
                       "Settings says Not encrypted only for an http:// server")
        XCTAssertTrue(mapsPicker.label.contains("Apple Maps") || (mapsPicker.value as? String) == "Apple Maps",
                      "Apple Maps chosen: \(mapsPicker.label)")
        XCTAssertTrue(app.staticTexts["Install Google Maps or Waze to open addresses there."].exists,
                      "footer for a phone with no other maps app")
        attach("19 settings")
        app.buttons["settings-done"].tap()
        XCTAssertTrue(app.navigationBars["Contacts"].waitForExistence(timeout: 3), "Done closes Settings")

        signOut(app)
        XCTAssertTrue(serverField.waitForExistence(timeout: 5), "signed out at the end")

        // A failed sign-in gives the token back to the field, which sign-in empties (#6).
        method.tap()
        paste("meerkat_moorcat-live-ui-invalid", into: tokenField, app)
        tapSignIn(server: url, app)
        XCTAssertTrue(signInError.waitForExistence(timeout: 30), "rejected token shows an error")
        let restored = (tokenField.value as? String) ?? ""
        XCTAssertFalse(restored.isEmpty || restored == tokenField.placeholderValue, "token restored after a failed sign-in")
        attach("15 failed sign-in")
    }

    /// #78: Add Reminder on a contact, then a swipe Complete on the Reminders tab. A `once`
    /// reminder is deleted when completed. #158: its completion then shows on the contact page, and
    /// the test deletes it there, so a passing run leaves nothing behind.
    @MainActor
    func testReminderAddAndComplete() throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard env["MEERKAT_ALLOW_WRITES"] == "1" else {
            throw XCTSkip("Set MEERKAT_ALLOW_WRITES=1 to add and complete a test reminder on this server.")
        }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "contact list loaded")
        guard rows.firstMatch.exists else { return }

        rows.firstMatch.tap()
        let add = app.buttons["Add Reminder"]
        for _ in 0..<15 where !(add.exists && add.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(add.isHittable, "Add Reminder on the contact page")
        add.tap()
        let message = "Moor Cat UI test \(Date.now.formatted(.iso8601))"
        let field = detail("reminder-editor-message", app)
        XCTAssertTrue(field.waitForExistence(timeout: 3), "the reminder editor opened")
        replaceText(in: field, with: message)
        attach("r1 new reminder")
        app.buttons["Save"].tap()

        let mine = NSPredicate(format: "label CONTAINS %@", message)
        let onContact = app.descendants(matching: .any).matching(identifier: "reminder-row").matching(mine).firstMatch
        XCTAssertTrue(onContact.waitForExistence(timeout: 15), "the saved reminder shows on the contact page")
        attach("r2 saved reminder")

        app.tabBars.buttons["Reminders"].tap()
        let agenda = app.descendants(matching: .any).matching(identifier: "agenda-row").matching(mine).firstMatch
        for _ in 0..<15 where !(agenda.exists && agenda.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(agenda.isHittable, "the new reminder on the Reminders tab; delete \"\(message)\" by hand")
        guard agenda.isHittable else { return }
        agenda.swipeRight()
        let complete = app.buttons["Complete"]
        XCTAssertTrue(complete.waitForExistence(timeout: 3), "Complete behind a leading swipe")
        attach("r3 swipe complete")
        complete.tap()
        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: agenda)], timeout: 15),
                       .completed, "completing a once reminder removes its row; delete \"\(message)\" by hand if not")
        attach("r4 completed")

        app.tabBars.buttons["Contacts"].tap()
        backToList(app)
        rows.firstMatch.tap()
        let completed = app.descendants(matching: .any).matching(identifier: "reminder-completion-row")
            .matching(mine).firstMatch
        let tabBar = app.tabBars.firstMatch
        func reachable() -> Bool {
            completed.exists && completed.isHittable && !completed.frame.intersects(tabBar.frame)
        }
        // The first swipe waits for the history's download; the newest completion is the first row.
        _ = completed.waitForExistence(timeout: 5)
        for _ in 0..<20 where !reachable() { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
        XCTAssertTrue(reachable(), "the completed reminder on the contact page; delete \"\(message)\" in Meerkat if not")
        guard reachable() else { return }
        attach("r5 completed reminder on the contact page")
        completed.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3), "Delete behind a trailing swipe")
        delete.tap()
        let confirm = detail("reminder-completion-confirm-delete", app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete asks first; delete \"\(message)\" in Meerkat if not")
        attach("r6 confirm delete")
        confirm.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: completed)], timeout: 15),
                       .completed, "deleting removes the row; delete \"\(message)\" in Meerkat if not")
        attach("r7 completion deleted")
    }

    /// #79: Add Activity on a contact, then delete it from its editor, so a passing run leaves
    /// nothing behind.
    @MainActor
    func testActivityAddAndDelete() throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard env["MEERKAT_ALLOW_WRITES"] == "1" else {
            throw XCTSkip("Set MEERKAT_ALLOW_WRITES=1 to add and delete a test activity on this server.")
        }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "contact list loaded")
        guard rows.firstMatch.exists else { return }

        rows.firstMatch.tap()
        let add = app.buttons["Add Activity"]
        for _ in 0..<15 where !(add.exists && add.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(add.isHittable, "Add Activity on the contact page")
        add.tap()
        let title = "Moor Cat UI test \(Date.now.formatted(.iso8601))"
        let field = detail("activity-editor-title", app)
        XCTAssertTrue(field.waitForExistence(timeout: 3), "the activity editor opened")
        replaceText(in: field, with: title)
        attach("a1 new activity")
        app.buttons["Save"].tap()

        let mine = app.descendants(matching: .any).matching(identifier: "activity-row")
            .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(field.waitForNonExistence(timeout: 15), "saving closes the editor")
        // The newest activity is the first, and the page can be scrolled past it: a List builds only
        // the rows near the screen.
        for _ in 0..<15 where !mine.exists { app.collectionViews.firstMatch.swipeDown(velocity: .slow) }
        XCTAssertTrue(mine.waitForExistence(timeout: 15), "the saved activity shows on the contact page")
        guard mine.exists else { return }
        for _ in 0..<15 where !mine.isHittable { app.collectionViews.firstMatch.swipeUp() }
        attach("a2 saved activity")
        mine.tap()
        let delete = app.buttons["Delete Activity"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "the editor opened the saved activity")
        for _ in 0..<5 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        let confirm = detail("activity-editor-confirm-delete", app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete asks first; delete \"\(title)\" by hand if not")
        attach("a3 confirm delete")
        confirm.tap()
        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: mine)], timeout: 15),
                       .completed, "deleting removes the row; delete \"\(title)\" by hand if not")
        attach("a4 deleted")

        // #189: Add Circle in the editor. It cancels, so it saves nothing. It starts on the Activities tab,
        // where the editor opens with no people: every circle the app lists then adds someone.
        backToRoot("Contacts", app)
        app.buttons["contact-filter"].tap()
        let all = app.buttons["All Contacts"]
        let circle = all.waitForExistence(timeout: 3) ? firstCircle(under: all, app)?.label : nil
        guard let circle else { return }
        all.tap()
        selectTab("Activities", app)
        app.buttons["activities-new"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the activity editor opened with no people")
        let addCircle = app.buttons["activity-editor-people-add-circle"]
        for _ in 0..<5 where !(addCircle.exists && addCircle.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(addCircle.exists && addCircle.isHittable, "Add Circle, because the contact list has circles")
        guard addCircle.exists else { return }
        let person = detail("activity-editor-people-chosen", app)
        XCTAssertFalse(person.exists, "no one is chosen yet")
        addCircle.tap()
        let choice = app.buttons[circle].firstMatch
        XCTAssertTrue(choice.waitForHittable(timeout: 3), "\(circle) in the Add Circle menu")
        attach("a5 circle menu")
        guard choice.exists else { return }
        choice.tap()
        XCTAssertTrue(person.waitForExistence(timeout: 3), "the people of \(circle) are listed")
        attach("a6 circle added")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Cancel closes the editor")
    }

    /// #157: an activity with only a title, made, opened and deleted on the Activities tab, so a
    /// passing run leaves nothing behind.
    @MainActor
    func testActivityWithNoPeople() throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard env["MEERKAT_ALLOW_WRITES"] == "1" else {
            throw XCTSkip("Set MEERKAT_ALLOW_WRITES=1 to add and delete a test activity on this server.")
        }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "contact list loaded")
        guard rows.firstMatch.exists else { return }

        app.tabBars.buttons["Activities"].tap()
        let add = app.buttons["activities-new"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "New Activity on the Activities tab")
        add.tap()
        let title = "Moor Cat UI test \(Date.now.formatted(.iso8601))"
        let field = detail("activity-editor-title", app)
        XCTAssertTrue(field.waitForExistence(timeout: 3), "the activity editor opened")
        replaceText(in: field, with: title)
        attach("n1 new activity")
        app.buttons["Save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 15), "a title is enough to save")

        // Activities dated after today come first, so the new one can start below the screen.
        let mine = app.descendants(matching: .any).matching(identifier: "activity-list-row")
            .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        let tabBar = app.tabBars.firstMatch
        func reachable() -> Bool { mine.exists && mine.isHittable && !mine.frame.intersects(tabBar.frame) }
        for _ in 0..<15 where !reachable() { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
        XCTAssertTrue(reachable(), "the new activity on the Activities tab; delete \"\(title)\" by hand")
        guard reachable() else { return }
        attach("n2 activity with no people")
        mine.tap()
        let edit = app.buttons["activity-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3), "the activity opened on its own page")
        XCTAssertFalse(detail("activity-participant", app).exists, "no people on the page")
        attach("n3 activity page")
        edit.tap()
        let delete = app.buttons["Delete Activity"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "the editor opened the activity")
        for _ in 0..<5 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        let confirm = detail("activity-editor-confirm-delete", app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete asks first; delete \"\(title)\" by hand if not")
        XCTAssertFalse(app.staticTexts["It is deleted for everyone who took part."].exists, "no one took part")
        attach("n4 confirm delete")
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Activities"].waitForExistence(timeout: 15), "back on the list after the delete")
        XCTAssertTrue(mine.waitForNonExistence(timeout: 5), "the row is gone; delete \"\(title)\" by hand if not")
        attach("n5 deleted")
    }

    /// #194: a new note on a contact is found from the Contacts tab, opens its contact, and is deleted from
    /// its page, so a passing run leaves nothing behind.
    @MainActor
    func testSearchEverything() throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard env["MEERKAT_ALLOW_WRITES"] == "1" else {
            throw XCTSkip("Set MEERKAT_ALLOW_WRITES=1 to add, find and delete a test note on this server.")
        }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "contact list loaded")
        guard rows.firstMatch.exists else { return }

        rows.firstMatch.tap()
        let add = app.buttons["Add Note"]
        for _ in 0..<25 where !(add.exists && add.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(add.isHittable, "Add Note on the contact page")
        let contact = app.navigationBars.firstMatch.identifier
        add.tap()
        let word = "UITest\(Int(Date.now.timeIntervalSince1970))"
        let text = detail("note-editor-text", app)
        XCTAssertTrue(text.waitForExistence(timeout: 3), "the note editor opened")
        replaceText(in: text, with: "Moor Cat \(word)")
        app.buttons["Save"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 15), "saving closes the note editor")

        backToList(app)
        let search = app.searchFields.firstMatch
        for _ in 0..<3 where !search.exists { app.collectionViews.firstMatch.swipeDown() }
        replaceText(in: search, with: word)
        let mine = app.descendants(matching: .any).matching(identifier: "search-note-row")
            .matching(NSPredicate(format: "label CONTAINS %@", word)).firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 5), "the search finds the note; delete \"\(word)\" on \(contact) by hand")
        guard mine.exists else { return }
        XCTAssertTrue(mine.label.contains(contact), "the row names \(contact): \(mine.label)")
        XCTAssertFalse(rows.firstMatch.exists, "no contact has the word")
        attach("s1 note found")
        // The empty part of the row, away from its text.
        mine.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()

        let content = detail("journal-note", app)
        XCTAssertTrue(content.waitForExistence(timeout: 3), "the note opened on its own page")
        XCTAssertTrue(content.label.contains(word), "it is the test note: \(content.label)")
        attach("s2 note page")
        detail("note-contact", app).coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
        let page = app.navigationBars[contact]
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the note opens its contact; delete \"\(word)\" by hand if not")
        guard page.exists else { return }
        attach("s3 contact of the note")
        page.buttons.element(boundBy: 0).tap()

        let edit = app.buttons["note-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "back on the note")
        edit.tap()
        let delete = app.buttons["Delete Note"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "the editor opened the note")
        for _ in 0..<5 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        let confirm = detail("note-editor-confirm-delete", app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete asks first; delete \"\(word)\" by hand if not")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No Results for “\(word)”"].waitForExistence(timeout: 15),
                      "back on the results, with the note gone; delete \"\(word)\" by hand if not")
        XCTAssertFalse(mine.exists, "no row for the deleted note")
        attach("s4 note gone")
    }

    /// #195: makes two contacts, selects both, adds a new circle to them in one change and sees it on a
    /// contact, then deletes both for good. Selects only the contacts it made. Only on Meerkat 2.0.
    @MainActor
    func testBulkEdit() async throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard env["MEERKAT_ALLOW_WRITES"] == "1" else {
            throw XCTSkip("Set MEERKAT_ALLOW_WRITES=1 to add, change and delete two test contacts on this server.")
        }
        guard try await isMeerkat2(url, token) else { throw XCTSkip("This server is older than Meerkat 2.0.") }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(app.buttons["contact-add"].waitForExistence(timeout: 60), "contact list loaded")

        let last = "UITest\(Int(Date.now.timeIntervalSince1970))"
        let circle = "Circle \(last)"
        let names = ["Moorcata \(last)", "Moorcatb \(last)"]
        let first = detail("contact-editor-first-name", app)
        for name in names {
            XCTAssertTrue(app.buttons["contact-add"].waitForHittable(timeout: 5), "New Contact on the list")
            app.buttons["contact-add"].tap()
            XCTAssertTrue(first.waitForExistence(timeout: 3), "the contact editor opened")
            replaceText(in: first, with: String(name.prefix { $0 != " " }))
            replaceText(in: detail("contact-editor-last-name", app), with: last)
            app.buttons["contact-editor-save"].tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 15), "the page of \(name) opens")
            guard app.navigationBars[name].exists else { return }
            backToList(app)
        }

        app.buttons["contact-filter"].tap()
        app.buttons["contacts-select"].tap()
        let edit = app.buttons["contacts-select-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3), "the selection's bar")
        XCTAssertFalse(edit.isEnabled, "nothing is selected yet")
        XCTAssertFalse(app.tabBars.firstMatch.isHittable, "the bar takes the place of the tab bar")
        let search = app.searchFields.firstMatch
        for _ in 0..<3 where !search.exists { app.collectionViews.firstMatch.swipeDown() }
        replaceText(in: search, with: last)
        let mine = names.map { rows.matching(NSPredicate(format: "label CONTAINS %@", $0)).firstMatch }
        for (name, row) in zip(names, mine) { XCTAssertTrue(row.waitForExistence(timeout: 5), "the search finds \(name)") }
        guard mine.allSatisfy(\.exists) else { return }
        for row in mine { row.tap() }
        XCTAssertTrue(edit.waitForHittable(timeout: 5), "the bar is above the keyboard")
        XCTAssertEqual(edit.label, "Edit 2 Selected Contacts", "a tap selects a row and opens nothing")
        attach("b1 two selected")
        guard edit.label == "Edit 2 Selected Contacts" else { return }
        edit.tap()

        let newCircle = detail("bulk-edit-new-circle", app)
        XCTAssertTrue(app.buttons["bulk-edit-apply"].waitForExistence(timeout: 3), "the edit form opened")
        XCTAssertFalse(app.buttons["bulk-edit-apply"].isEnabled, "no change yet")
        for _ in 0..<15 where !(newCircle.exists && newCircle.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(newCircle.exists && newCircle.isHittable, "New Circle in the form")
        replaceText(in: newCircle, with: circle)
        app.buttons["bulk-edit-add-circle"].tap()
        attach("b2 new circle")
        app.buttons["bulk-edit-apply"].tap()
        let result = app.alerts["2 Contacts Changed"]
        XCTAssertTrue(result.waitForExistence(timeout: 30), "the app says how many contacts changed; delete \(last) by hand if not")
        guard result.exists else { return }
        attach("b3 result")
        result.buttons["OK"].tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5), "the selection ended")

        for (index, name) in names.enumerated() {
            let row = mine[index]
            XCTAssertTrue(row.waitForHittable(timeout: 5), "\(name) is still in the results; delete \(last) by hand if not")
            row.tap()
            let page = app.navigationBars[name]
            XCTAssertTrue(page.waitForExistence(timeout: 5), "a tap opens \(name) again")
            guard page.exists else { return }
            // The refresh after the change brings it.
            XCTAssertTrue(waitForLabel(detail("contact-circles", app), "Circles: \(circle)", timeout: 60), "\(name) is in the new circle")
            attach("b\(4 + index) circle on the contact")
            app.buttons["contact-edit"].tap()
            XCTAssertTrue(first.waitForExistence(timeout: 10), "the editor opened \(name)")
            let delete = app.buttons["contact-editor-delete"]
            for _ in 0..<15 where !(delete.exists && delete.isHittable) { app.swipeUp() }
            delete.tap()
            let confirm = detail("contact-editor-confirm-delete", app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete asks first; delete \(last) by hand if not")
            confirm.tap()
            XCTAssertTrue(page.waitForNonExistence(timeout: 15), "the page of the deleted \(name) closes")
        }

        // The list's search is still open, and it hides the Settings button.
        app.navigationBars["Contacts"].buttons["Close"].tap()
        openSettingsScreen("settings-trash", titled: "Trash", app)
        for name in names {
            let trashed = app.descendants(matching: .any).matching(identifier: "trash-row")
                .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            XCTAssertTrue(trashed.waitForExistence(timeout: 15), "the trash lists \(name)")
            guard trashed.exists else { continue }
            trashed.swipeLeft()
            let purge = app.buttons["trash-delete"].firstMatch
            XCTAssertTrue(purge.waitForExistence(timeout: 3), "Delete for Good behind a trailing swipe")
            purge.tap()
            let confirm = detail("trash-confirm-delete", app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete for Good asks first; purge \(name) by hand if not")
            confirm.tap()
            XCTAssertTrue(trashed.waitForNonExistence(timeout: 15), "the row is gone; purge \(name) by hand if not")
        }
        closeSettingsScreen(app)
    }

    /// #159: a relationship whose other contact is made from the picker. Deletes the contact, then the
    /// relationship it leaves unlinked, so a passing run leaves nothing behind.
    @MainActor
    func testRelationshipWithANewContact() throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard env["MEERKAT_ALLOW_WRITES"] == "1" else {
            throw XCTSkip("Set MEERKAT_ALLOW_WRITES=1 to add and delete a test contact and relationship on this server.")
        }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "contact list loaded")
        guard rows.firstMatch.exists else { return }

        rows.firstMatch.tap()
        let add = app.buttons["relationship-add"]
        for _ in 0..<15 where !(add.exists && add.isHittable) { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
        XCTAssertTrue(add.isHittable, "Add Relationship on the contact page")
        add.tap()
        let last = "UITest\(Int(Date.now.timeIntervalSince1970))"
        let label = detail("relationship-editor-label", app)
        XCTAssertTrue(label.waitForExistence(timeout: 3), "the relationship editor opened")
        replaceText(in: label, with: "Friend")
        replaceText(in: detail("relationship-editor-name", app), with: "Moorcat \(last)")
        detail("relationship-editor-link", app).tap()

        let new = app.buttons["participant-new-contact"]
        XCTAssertTrue(new.waitForExistence(timeout: 3), "New Contact in the picker")
        attach("r1 picker")
        // The row must take a tap under the No Results view too.
        let search = app.searchFields.firstMatch
        replaceText(in: search, with: last)
        XCTAssertTrue(app.staticTexts["No Results for “\(last)”"].waitForExistence(timeout: 3), "no contact has the name yet")
        attach("r2 no results")
        new.tap()
        let first = detail("contact-editor-first-name", app)
        XCTAssertTrue(first.waitForExistence(timeout: 3), "the contact editor opened")
        XCTAssertEqual(first.value as? String, "Moorcat")
        XCTAssertEqual(detail("contact-editor-last-name", app).value as? String, last)
        attach("r3 new contact")
        app.buttons["contact-editor-save"].tap()

        XCTAssertTrue(first.waitForNonExistence(timeout: 15), "saving closes the contact editor")
        let unlink = detail("relationship-editor-unlink", app)
        XCTAssertTrue(unlink.waitForExistence(timeout: 5), "back on the relationship form, linked; delete \(last) by hand if not")
        attach("r4 linked")
        app.buttons["relationship-editor-save"].tap()
        XCTAssertTrue(unlink.waitForNonExistence(timeout: 15), "saving closes the relationship editor")

        let mine = NSPredicate(format: "label CONTAINS %@", last)
        let linked = app.descendants(matching: .any).matching(identifier: "tie-row-linked").matching(mine).firstMatch
        XCTAssertTrue(linked.waitForExistence(timeout: 5), "the linked row; delete \(last) by hand if not")
        guard linked.exists else { return }
        attach("r5 contact page")
        linked.tap()
        let page = app.navigationBars["Moorcat \(last)"]
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the row opens the new contact")
        app.buttons["contact-edit"].tap()
        let deleteContact = app.buttons["contact-editor-delete"]
        XCTAssertTrue(first.waitForExistence(timeout: 10), "the editor opened the new contact")
        for _ in 0..<15 where !(deleteContact.exists && deleteContact.isHittable) { app.swipeUp() }
        deleteContact.tap()
        let confirmContact = detail("contact-editor-confirm-delete", app)
        XCTAssertTrue(confirmContact.waitForExistence(timeout: 3), "Delete asks first; delete \(last) by hand if not")
        confirmContact.tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 15), "the deleted contact's page closes")

        let unlinked = app.descendants(matching: .any).matching(identifier: "tie-row-unlinked").matching(mine).firstMatch
        XCTAssertTrue(unlinked.waitForExistence(timeout: 5), "the relationship stays, unlinked; delete it by hand if not")
        guard unlinked.exists else { return }
        unlinked.tap()
        let delete = app.buttons["relationship-editor-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "the editor opened the relationship")
        for _ in 0..<5 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        let confirm = detail("relationship-editor-confirm-delete", app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete asks first")
        confirm.tap()
        XCTAssertTrue(unlinked.waitForNonExistence(timeout: 15), "the row is gone")
        attach("r6 deleted")
    }

    /// #176: a menu that closes while a text field has the keyboard must not scroll the editor back to
    /// that field. It opens new records and cancels them, so it writes nothing.
    @MainActor
    func testEditorMenusKeepTheirPlace() throws {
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
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "contact list loaded")
        guard rows.firstMatch.exists else { return }

        /// Drags the form by a part of the screen's height, clear of the keyboard. Down shows later rows.
        func drag(down: Bool) {
            let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.45))
            let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25))
            (down ? low : high).press(forDuration: 0.05, thenDragTo: down ? high : low, withVelocity: .slow,
                                      thenHoldForDuration: 0.2)
        }
        func inReach(_ element: XCUIElement) -> Bool {
            guard element.exists && element.isHittable else { return false }
            let keyboard = app.keyboards.firstMatch
            return !keyboard.exists || element.frame.maxY < keyboard.frame.minY - 60
        }
        func reach(_ element: XCUIElement, down: Bool, _ what: String) {
            for _ in 0..<25 where !inReach(element) { drag(down: down) }
            XCTAssertTrue(inReach(element), what)
        }
        func open(_ add: XCUIElement, _ editor: String) {
            backToRoot("Contacts", app)
            rows.firstMatch.tap()
            for _ in 0..<25 where !(add.exists && add.isHittable) { app.collectionViews.firstMatch.swipeUp(velocity: .slow) }
            XCTAssertTrue(add.isHittable, "\(editor): the Add button on the contact page")
            add.tap()
            XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5), "\(editor): the editor opened")
        }
        func check(_ editor: String, focus field: XCUIElement, down: Bool, menu: XCUIElement, choose: String) {
            reach(field, down: !down, "\(editor): the text field")
            field.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "\(editor): the keyboard is up")
            reach(menu, down: down, "\(editor): the menu")
            drag(down: down)
            if !inReach(menu) { drag(down: !down) }
            let before = menu.frame.minY
            attach("\(editor) before")
            menu.tap()
            let choice = app.buttons[choose].firstMatch
            XCTAssertTrue(choice.waitForHittable(timeout: 3), "\(editor): \(choose) in the menu")
            guard choice.exists else { return }
            choice.tap()
            // The jump is animated.
            _ = XCTWaiter.wait(for: [expectation(description: "the form settles")], timeout: 1.5)
            attach("\(editor) after")
            XCTAssertTrue(menu.exists, "\(editor): the menu is still on the screen")
            if menu.exists {
                XCTAssertEqual(menu.frame.minY, before, accuracy: 30, "\(editor): the form stays where it was")
            }
        }
        func cancel() {
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.buttons["Cancel"].waitForNonExistence(timeout: 5), "Cancel closes the editor")
        }
        let year = Calendar(identifier: .gregorian).component(.year, from: .now)

        open(app.buttons["relationship-add"], "Relationship")
        let start = app.buttons["relationship-start-add"]
        for _ in 0..<8 where !start.exists { drag(down: true) }
        // Meerkat 1.8.0 has no dates on a relationship and no gifts.
        let isVersion2 = start.exists
        if isVersion2 {
            reach(start, down: true, "Relationship: Add Start Date")
            start.tap()
            let yearMenu = app.buttons.matching(identifier: "relationship-start").firstMatch
            check("Relationship", focus: detail("relationship-editor-label", app), down: true,
                  menu: yearMenu, choose: String(year - 1))
        }
        cancel()

        open(app.buttons["job-add"], "Job")
        reach(app.buttons["job-start-add"], down: true, "Job: Add Start Date")
        app.buttons["job-start-add"].tap()
        check("Job, field above", focus: detail("job-editor-organization", app), down: true,
              menu: app.buttons.matching(identifier: "job-start").firstMatch, choose: String(year - 1))
        check("Job, field below", focus: detail("job-editor-notes", app), down: false,
              menu: app.buttons.matching(identifier: "job-start").firstMatch, choose: String(year - 2))
        cancel()

        guard isVersion2 else { return }
        open(app.buttons["gift-add"], "Gift")
        reach(app.buttons["gift-date-add"], down: true, "Gift: Add Date")
        app.buttons["gift-date-add"].tap()
        check("Gift", focus: detail("gift-editor-title", app), down: true,
              menu: app.buttons.matching(identifier: "gift-date").firstMatch, choose: String(year - 1))
        cancel()
    }

    /// #161: Hide Empty Fields changes a contact page, and a custom field is added, renamed and
    /// removed. Each setting goes back, so a passing run leaves the account as it was.
    @MainActor
    func testFieldSettings() throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard env["MEERKAT_ALLOW_WRITES"] == "1" else {
            throw XCTSkip("Set MEERKAT_ALLOW_WRITES=1 to change this account's field settings and put them back.")
        }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "contact list loaded")
        guard rows.firstMatch.exists else { return }

        openSettingsScreen("settings-contact-fields", titled: "Contact Fields", app)
        attach("f1 contact fields")
        let hideEmpty = detail("hide-empty-fields", app)
        let wasHiding = hideEmpty.value as? String == "1"
        for hides in [!wasHiding, wasHiding] {
            let wanted = NSPredicate(format: "value == %@", hides ? "1" : "0")
            for _ in 0..<3 where !wanted.evaluate(with: hideEmpty) {
                hideEmpty.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
                _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wanted, object: hideEmpty)], timeout: 3)
            }
            XCTAssertTrue(wanted.evaluate(with: hideEmpty), "Hide Empty Fields \(hides ? "on" : "off"); "
                + "put it back to \(wasHiding ? "on" : "off") by hand if not")
            closeSettingsScreen(app)

            rows.firstMatch.tap()
            let empty = detail("detail-empty", app)
            _ = app.staticTexts["Relationships"].waitForExistence(timeout: 3)
            for _ in 0..<6 where !empty.exists { app.collectionViews.firstMatch.swipeUp() }
            XCTAssertEqual(empty.exists, !hides, "empty fields \(hides ? "hidden" : "shown") on the contact page")
            attach("f2 contact page, empty fields \(hides ? "hidden" : "shown")")
            backToList(app)
            openSettingsScreen("settings-contact-fields", titled: "Contact Fields", app)
        }
        closeSettingsScreen(app)

        openSettingsScreen("settings-custom-fields", titled: "Custom Fields", app)
        attach("f3 custom fields")
        let name = "UI test \(Int(Date.now.timeIntervalSince1970))"
        let nameField = detail("custom-field-name", app)
        func row(_ name: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "custom-field-row")
                .matching(NSPredicate(format: "label == %@", name)).firstMatch
        }
        func save(_ name: String) {
            XCTAssertTrue(nameField.waitForExistence(timeout: 3), "the name sheet opened")
            replaceText(in: nameField, with: name)
            attach("f4 name sheet, \(name)")
            app.buttons["custom-field-save"].tap()
            XCTAssertTrue(nameField.waitForNonExistence(timeout: 5), "Save closes the sheet")
            for _ in 0..<5 where !(row(name).exists && row(name).isHittable) { app.swipeUp() }
            XCTAssertTrue(row(name).isHittable, "\(name) in the list; remove it by hand if the test stops")
        }
        let add = app.buttons["custom-field-add"]
        for _ in 0..<5 where !(add.exists && add.isHittable) { app.swipeUp() }
        add.tap()
        save(name)
        row(name).tap()
        save(name + " B")
        XCTAssertFalse(row(name).exists, "the rename replaced the old name")

        let renamed = row(name + " B")
        guard renamed.exists else { return }
        renamed.swipeLeft()
        let remove = app.buttons["Remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 3), "Remove behind a trailing swipe")
        remove.tap()
        let confirm = detail("custom-field-confirm-remove", app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Remove asks first; remove \(name) B by hand if not")
        attach("f5 confirm remove")
        confirm.tap()
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 5), "the row is gone; remove \(name) B by hand if not")
        // The list shows a change before the server has it. A change that didn't land shows an alert.
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 6), "every change landed")
        attach("f6 removed")
        closeSettingsScreen(app)
    }

    /// #192: sets the birthday filter to one circle, sees the Birthdays tab say so, and puts All Contacts
    /// back. The account's old filter returns through the API at the end, also after a failed step.
    @MainActor
    func testBirthdayFilter() async throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard env["MEERKAT_ALLOW_WRITES"] == "1" else {
            throw XCTSkip("Set MEERKAT_ALLOW_WRITES=1 to change this account's birthday filter and put it back.")
        }
        guard try await isMeerkat2(url, token) else { throw XCTSkip("This server is older than Meerkat 2.0.") }
        let old = try await birthdayFilter(url, token)
        addTeardownBlock { @MainActor in
            let restored = try await self.birthdayFilter(url, token, set: old)
            XCTAssertEqual(restored, old, "put the birthday filter back by hand to \(old)")
        }
        _ = try await birthdayFilter(url, token, set: BirthdayFilterBody(mode: "all", circles: []))

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "contact list loaded")
        guard rows.firstMatch.exists else { return }

        let link = detail("settings-birthday-filter", app)
        let save = app.buttons["birthday-filter-save"]
        func saveFilter(shownAs label: String) {
            save.tap()
            let shown = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", label, label)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: link)], timeout: 5),
                           .completed, "Save goes back to Settings, which shows \(label)")
            // Settings shows a change before the server has it. A change that didn't land shows an alert.
            XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 4), "the change landed")
            attach("n3 settings, \(label)")
            app.buttons["settings-done"].tap()
        }

        openSettingsScreen("settings-birthday-filter", titled: "Birthday Filter", app)
        XCTAssertTrue(app.buttons["birthday-filter-all"].isSelected, "All Contacts is chosen")
        XCTAssertFalse(save.isEnabled, "nothing to save yet")
        app.buttons["birthday-filter-only"].tap()
        let circle = app.buttons["birthday-filter-circle"].firstMatch
        guard circle.waitForExistence(timeout: 3) else { throw XCTSkip("No contact on this server has a circle.") }
        XCTAssertFalse(save.isEnabled, "this choice needs a circle")
        attach("n1 no circle chosen")
        // The empty part of the row, away from its text.
        circle.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertTrue(circle.isSelected, "a tap anywhere on the row chooses the circle")
        XCTAssertTrue(save.isEnabled, "a circle is chosen")
        attach("n2 one circle chosen")
        let label = "Only \(circle.label)"
        saveFilter(shownAs: label)

        selectTab("Birthdays", app)
        let subtitle = app.navigationBars.staticTexts[label]
        XCTAssertTrue(subtitle.waitForExistence(timeout: 5), "the Birthdays tab says which filter is on")
        attach("n4 birthdays, one circle")

        openSettingsScreen("settings-birthday-filter", titled: "Birthday Filter", app)
        XCTAssertTrue(circle.waitForExistence(timeout: 3) && circle.isSelected, "the screen opens with the saved circle")
        app.buttons["birthday-filter-all"].tap()
        XCTAssertTrue(circle.waitForNonExistence(timeout: 3), "All Contacts needs no circles")
        saveFilter(shownAs: "All Contacts")
        XCTAssertTrue(subtitle.waitForNonExistence(timeout: 5), "the Birthdays tab says no filter")
        attach("n5 birthdays, all contacts")
        selectTab("Contacts", app)
    }

    /// #85: the Meerkat 2.0 fields, all on a test contact of its own: note, pronouns and a typed gender,
    /// a relationship with dates, a gift (#153), a life event (#151), an activity over several days, the "Me" mark
    /// and a hidden Employment History. Deletes the gift, the life event, the activity and the contact, restores
    /// the contact from the trash, then deletes it again and for good, so a passing run leaves nothing (#152). It acts only on the trash row with
    /// its own unique name, and never taps Empty: the trash can hold real contacts of the account.
    @MainActor
    func testMeerkat2Fields() throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard env["MEERKAT_ALLOW_WRITES"] == "1" else {
            throw XCTSkip("Set MEERKAT_ALLOW_WRITES=1 to add and delete a test contact on this server.")
        }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        app.buttons["sign-in-method-button"].tap()
        paste(token, into: app.secureTextFields["token-field"], app)
        tapSignIn(server: url, app)
        let rows = app.descendants(matching: .any).matching(identifier: "contact-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "contact list loaded")
        guard rows.firstMatch.exists else { return }

        app.buttons["settings-button"].tap()
        XCTAssertTrue(app.buttons["settings-done"].waitForExistence(timeout: 3), "Settings opened")
        let selfContact = detail("settings-self-contact", app)
        for _ in 0..<4 where !(selfContact.exists && selfContact.isHittable) { app.swipeUp() }
        let hasSelfSection = selfContact.exists
        let marksAnother = app.buttons["settings-self-contact-remove"].exists
        app.buttons["settings-done"].tap()
        guard hasSelfSection else { throw XCTSkip("This server is older than Meerkat 2.0.") }
        guard !marksAnother else { throw XCTSkip("This account has a “Me” contact, which this test would replace.") }

        func reach(_ element: XCUIElement, _ what: String) {
            for _ in 0..<15 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(element.exists && element.isHittable, what)
        }
        func label(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        let last = "UITest\(Int(Date.now.timeIntervalSince1970))"
        XCTAssertTrue(app.buttons["contact-add"].waitForHittable(timeout: 5), "New Contact on the list")
        app.buttons["contact-add"].tap()
        let first = detail("contact-editor-first-name", app)
        XCTAssertTrue(first.waitForExistence(timeout: 3), "the contact editor opened")
        replaceText(in: first, with: "Moorcat")
        replaceText(in: detail("contact-editor-last-name", app), with: last)
        let gender = detail("contact-editor-gender", app)
        reach(gender, "Gender in the editor")
        app.buttons["contact-editor-gender-presets"].tap()
        app.buttons["Female"].tap()
        XCTAssertEqual(gender.value as? String, "Female", "a pick from the menu shows its label")
        // "Male" on the way is a built-in label: the text must go on after it.
        replaceText(in: gender, with: "Male presenting")
        XCTAssertEqual(gender.value as? String, "Male presenting")
        // The row is behind the keyboard; a scroll closes it.
        nudgeUp(app)
        replaceText(in: detail("contact-editor-pronouns", app), with: "they/them")
        attach("m1 gender and pronouns")
        nudgeUp(app)
        let note = detail("contact-editor-note", app)
        reach(note, "Note in the editor")
        replaceText(in: note, with: "A note for \(last)")
        attach("m2 note")
        app.buttons["contact-editor-save"].tap()
        let page = app.navigationBars["Moorcat \(last)"]
        XCTAssertTrue(page.waitForExistence(timeout: 15), "the new contact's page opens")
        guard page.exists else { return }
        addAndRemoveProfilePhoto(app)
        markDeceasedAndDeleteReminder("Call \(last)", app)

        reach(app.buttons["relationship-add"], "Add Relationship on the contact page")
        app.buttons["relationship-add"].tap()
        let type = detail("relationship-editor-label", app)
        XCTAssertTrue(type.waitForExistence(timeout: 3), "the relationship editor opened")
        replaceText(in: type, with: "Partner")
        replaceText(in: detail("relationship-editor-name", app), with: "Dana \(last)")
        for id in ["relationship-start-add", "relationship-end-add"] {
            reach(app.buttons[id], "\(id) in the editor")
            app.buttons[id].tap()
        }
        attach("m3 relationship dates")
        app.buttons["relationship-editor-save"].tap()
        XCTAssertTrue(type.waitForNonExistence(timeout: 15), "saving closes the relationship editor")
        let year = Calendar(identifier: .gregorian).component(.year, from: .now)
        XCTAssertTrue(label("\(year) – \(year)").waitForExistence(timeout: 5), "the row shows the relationship's dates")
        attach("m4 relationship row")

        reach(label("they/them"), "the pronouns on the contact page")
        XCTAssertTrue(label("Male presenting").exists, "the typed gender on the contact page")
        reach(label("A note for \(last)"), "the note on the contact page")
        attach("m5 contact page")

        func gift(_ title: String, _ status: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "gift-row")
                .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", title, status)).firstMatch
        }
        let giftTitle = detail("gift-editor-title", app)
        func openGift(_ row: XCUIElement) {
            reach(row, "the gift's row")
            row.tap()
            XCTAssertTrue(giftTitle.waitForExistence(timeout: 10), "the editor opened the gift")
        }
        func saveGift() {
            app.buttons["gift-editor-save"].tap()
            XCTAssertTrue(giftTitle.waitForNonExistence(timeout: 15), "saving closes the gift editor")
        }
        reach(app.buttons["gift-add"], "Add Gift on the contact page")
        app.buttons["gift-add"].tap()
        XCTAssertTrue(giftTitle.waitForExistence(timeout: 3), "the gift editor opened")
        replaceText(in: giftTitle, with: "Tea \(last)")
        replaceText(in: detail("gift-editor-link", app), with: "example.org/tea")
        attach("m5e gift editor")
        saveGift()
        XCTAssertTrue(gift("Tea \(last)", "Idea").waitForExistence(timeout: 5), "the row shows the title and the status")
        reach(detail("gift-link", app), "the gift's link")
        attach("m5f gift row")
        openGift(gift("Tea \(last)", "Idea"))
        replaceText(in: giftTitle, with: "Coffee \(last)")
        saveGift()
        XCTAssertTrue(gift("Coffee \(last)", "Idea").waitForExistence(timeout: 5), "the row shows the edited title")
        openGift(gift("Coffee \(last)", "Idea"))
        let markGiven = app.buttons["gift-editor-mark-given"]
        markGiven.tap()
        XCTAssertTrue(markGiven.waitForNonExistence(timeout: 3), "a given gift has no Mark as Given")
        attach("m5g gift marked as given")
        saveGift()
        XCTAssertTrue(gift("Coffee \(last)", "Given").waitForExistence(timeout: 5), "the row says Given")
        attach("m5h given gift")
        openGift(gift("Coffee \(last)", "Given"))
        reach(app.buttons["gift-editor-delete"], "Delete Gift in the editor")
        app.buttons["gift-editor-delete"].tap()
        let confirmGift = detail("gift-editor-confirm-delete", app)
        XCTAssertTrue(confirmGift.waitForExistence(timeout: 3), "Delete asks first")
        attach("m5i confirm gift delete")
        confirmGift.tap()
        XCTAssertTrue(gift(last, "Given").waitForNonExistence(timeout: 15), "the gift is gone")

        func lifeEvent(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "detail-text")
                .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Anniversary", text)).firstMatch
        }
        let eventType = detail("life-event-editor-type", app)
        let eventNote = detail("life-event-editor-note", app)
        func saveLifeEvent(note: String) {
            replaceText(in: eventNote, with: note)
            app.buttons["life-event-editor-save"].tap()
            XCTAssertTrue(eventType.waitForNonExistence(timeout: 15), "saving closes the life event editor")
        }
        reach(app.buttons["life-event-add"], "Add Life Event on the contact page")
        app.buttons["life-event-add"].tap()
        XCTAssertTrue(eventType.waitForExistence(timeout: 3), "the life event editor opened")
        app.buttons["life-event-editor-presets"].tap()
        app.buttons["Anniversary"].tap()
        XCTAssertEqual(eventType.value as? String, "Anniversary", "a pick from the menu fills the type")
        attach("m5a life event editor")
        saveLifeEvent(note: "Dinner \(last)")
        XCTAssertTrue(lifeEvent("Dinner \(last)").waitForExistence(timeout: 5), "the row shows the type and the note")
        reach(lifeEvent("Dinner \(last)"), "the life event's row")
        attach("m5b life event row")
        lifeEvent("Dinner \(last)").tap()
        XCTAssertTrue(eventType.waitForExistence(timeout: 10), "the editor opened the life event")
        saveLifeEvent(note: "Lunch \(last)")
        XCTAssertTrue(lifeEvent("Lunch \(last)").waitForExistence(timeout: 5), "the row shows the edited note")
        reach(lifeEvent("Lunch \(last)"), "the edited life event's row")
        attach("m5c edited life event")
        lifeEvent("Lunch \(last)").tap()
        XCTAssertTrue(eventType.waitForExistence(timeout: 10), "the editor opened the life event again")
        reach(app.buttons["life-event-editor-delete"], "Delete Life Event in the editor")
        app.buttons["life-event-editor-delete"].tap()
        let confirmEvent = detail("life-event-editor-confirm-delete", app)
        XCTAssertTrue(confirmEvent.waitForExistence(timeout: 3), "Delete asks first")
        attach("m5d confirm life event delete")
        confirmEvent.tap()
        XCTAssertTrue(lifeEvent(last).waitForNonExistence(timeout: 15), "the life event is gone")

        reach(app.buttons["Add Activity"], "Add Activity on the contact page")
        app.buttons["Add Activity"].tap()
        let title = detail("activity-editor-title", app)
        XCTAssertTrue(title.waitForExistence(timeout: 3), "the activity editor opened")
        replaceText(in: title, with: "Trip \(last)")
        reach(app.buttons["activity-editor-add-end-date"], "Add End Date in the editor")
        app.buttons["activity-editor-add-end-date"].tap()
        XCTAssertTrue(detail("activity-editor-end-date", app).waitForExistence(timeout: 3), "the end date's picker")
        attach("m6 activity end date")
        app.buttons["Save"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 15), "saving closes the activity editor")
        let trip = app.descendants(matching: .any).matching(identifier: "activity-row")
            .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", last, " – ")).firstMatch
        for _ in 0..<5 where !trip.exists { app.swipeDown(velocity: .slow) }
        reach(trip, "the activity shows its first and last day; delete \"Trip \(last)\" by hand if not")
        attach("m7 activity row")
        trip.tap()
        reach(app.buttons["Delete Activity"], "Delete Activity in the editor")
        app.buttons["Delete Activity"].tap()
        let confirmTrip = detail("activity-editor-confirm-delete", app)
        XCTAssertTrue(confirmTrip.waitForExistence(timeout: 3), "Delete asks first")
        confirmTrip.tap()
        XCTAssertTrue(trip.waitForNonExistence(timeout: 15), "the activity is gone")

        addAndRemoveNotePhoto("Boat \(last)", app)

        backToList(app)
        openSettingsScreen("settings-self-contact", titled: "Me", app)
        let search = app.searchFields.firstMatch
        replaceText(in: search, with: last)
        let choice = app.descendants(matching: .any).matching(identifier: "participant-choice").firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "the contact in the picker")
        choice.tap()
        XCTAssertTrue(app.buttons["settings-self-contact-remove"].waitForExistence(timeout: 5), "Settings shows the mark")
        attach("m8 me in Settings")
        app.buttons["settings-done"].tap()
        setEmploymentHistory(on: false, app)
        let listSearch = app.searchFields.firstMatch
        for _ in 0..<3 where !listSearch.exists { app.collectionViews.firstMatch.swipeDown() }
        replaceText(in: listSearch, with: last)
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "the search finds the contact")
        rows.firstMatch.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the contact's page")
        XCTAssertTrue(detail("contact-me", app).waitForExistence(timeout: 3), "the Me badge")
        attach("m9 me, no employment history")
        reach(label("A note for \(last)"), "the page's end")
        XCTAssertFalse(app.buttons["job-add"].exists, "no Add Job while Employment History is hidden")

        /// From the contact's page, reached through the list's search.
        func deleteContact() {
            app.buttons["contact-edit"].tap()
            XCTAssertTrue(first.waitForExistence(timeout: 10), "the editor opened the contact")
            reach(app.buttons["contact-editor-delete"], "Delete Contact in the editor")
            app.buttons["contact-editor-delete"].tap()
            let confirm = detail("contact-editor-confirm-delete", app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete asks first; delete \(last) by hand if not")
            attach("m10 confirm delete")
            confirm.tap()
            XCTAssertTrue(page.waitForNonExistence(timeout: 15), "the deleted contact's page closes")
            // The list's search is still open, and it hides the Settings button.
            app.navigationBars["Contacts"].buttons["Close"].tap()
        }
        deleteContact()
        setEmploymentHistory(on: true, app)
        app.buttons["settings-button"].tap()
        for _ in 0..<4 where !(selfContact.exists && selfContact.isHittable) { app.swipeUp() }
        XCTAssertFalse(app.buttons["settings-self-contact-remove"].exists, "the delete took the mark off")
        app.buttons["settings-done"].tap()

        let mine = NSPredicate(format: "label CONTAINS %@", last)
        let trashed = app.descendants(matching: .any).matching(identifier: "trash-row").matching(mine).firstMatch
        openSettingsScreen("settings-trash", titled: "Trash", app)
        XCTAssertTrue(trashed.waitForExistence(timeout: 15), "the trash lists the deleted contact")
        attach("m11 trash")
        let restore = app.buttons.matching(identifier: "trash-restore").matching(mine).firstMatch
        // The push can still be moving, and iOS can drop a tap made then.
        for _ in 0..<3 where restore.exists && restore.isHittable {
            restore.tap()
            if trashed.waitForNonExistence(timeout: 10) { break }
        }
        XCTAssertFalse(trashed.exists, "the restore takes the row away")
        closeSettingsScreen(app)
        for _ in 0..<3 where !listSearch.exists { app.collectionViews.firstMatch.swipeDown() }
        replaceText(in: listSearch, with: last)
        let listed = rows.matching(mine).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 60), "the restored contact is in the list again")
        guard listed.exists else { return }
        attach("m12 restored")
        listed.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the restored contact's page")
        deleteContact()

        openSettingsScreen("settings-trash", titled: "Trash", app)
        XCTAssertTrue(trashed.waitForExistence(timeout: 15), "the trash lists the contact again")
        guard trashed.exists else { return }
        trashed.swipeLeft()
        let purge = app.buttons["trash-delete"].firstMatch
        XCTAssertTrue(purge.waitForExistence(timeout: 3), "Delete for Good behind a trailing swipe")
        purge.tap()
        let confirmPurge = detail("trash-confirm-delete", app)
        XCTAssertTrue(confirmPurge.waitForExistence(timeout: 3), "Delete for Good asks first; purge \(last) by hand if not")
        attach("m13 confirm delete for good")
        confirmPurge.tap()
        XCTAssertTrue(trashed.waitForNonExistence(timeout: 15), "the row is gone; purge \(last) by hand if not")
        closeSettingsScreen(app)
    }

    /// On the page of a contact with no birthday and no reminder: adds a reminder, then marks the contact
    /// as born and deceased today and deletes the reminder in the question that follows (#188).
    @MainActor
    private func markDeceasedAndDeleteReminder(_ message: String, _ app: XCUIApplication) {
        func reach(_ element: XCUIElement, _ what: String) {
            for _ in 0..<15 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(element.exists && element.isHittable, what)
        }
        reach(app.buttons["Add Reminder"], "Add Reminder on the contact page")
        app.buttons["Add Reminder"].tap()
        let field = detail("reminder-editor-message", app)
        XCTAssertTrue(field.waitForExistence(timeout: 3), "the reminder editor opened")
        replaceText(in: field, with: message)
        app.buttons["Save"].tap()
        let reminder = app.descendants(matching: .any).matching(identifier: "reminder-row")
            .matching(NSPredicate(format: "label CONTAINS %@", message)).firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: 15), "the saved reminder shows on the contact page")

        app.buttons["contact-edit"].tap()
        XCTAssertTrue(detail("contact-editor-first-name", app).waitForExistence(timeout: 10), "the editor opened the contact")
        reach(app.buttons["contact-editor-add-birthday"], "Add Birthday in the editor")
        app.buttons["contact-editor-add-birthday"].tap()
        let deceased = app.switches["contact-editor-deceased"].firstMatch
        let addDeath = app.buttons["contact-editor-add-deceased-date"]
        reach(deceased, "Deceased in the editor")
        for _ in 0..<3 where !addDeath.exists {
            deceased.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            _ = addDeath.waitForExistence(timeout: 3)
        }
        reach(addDeath, "Add Date of Death in the editor")
        addDeath.tap()
        attach("d1 deceased")
        app.buttons["contact-editor-save"].tap()

        let delete = detail("contact-reminders-delete", app)
        XCTAssertTrue(delete.waitForExistence(timeout: 15), "the page asks about the reminder after the save")
        XCTAssertTrue(app.alerts["Delete this contact's reminder?"].exists, "one reminder")
        XCTAssertTrue(detail("contact-reminders-keep", app).exists, "Keep")
        attach("d2 reminder question")
        guard delete.exists else { return }
        delete.tap()
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 15), "the reminder is gone")
        let age = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "(died at age 0)")).firstMatch
        for _ in 0..<8 where !(age.exists && age.isHittable) { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(age.exists, "the birthday shows the age at death")
        XCTAssertFalse(app.alerts.firstMatch.exists, "the delete landed")
        attach("d3 age at death")
    }

    /// On the page of a contact with no photo: chooses one, then removes it (#114).
    @MainActor
    private func addAndRemoveProfilePhoto(_ app: XCUIApplication) {
        let change = app.buttons["contact-photo-change"]
        let photo = detail("contact-photo-full", app)
        let remove = app.buttons["contact-photo-remove"]
        XCTAssertTrue(change.waitForHittable(timeout: 5), "Change Photo on the contact page")
        // With no photo there is nothing to remove, so the tap opens the picker, not the menu.
        pickPhoto(0, change, app)
        let choose = app.buttons["photo-crop-choose"]
        XCTAssertTrue(choose.waitForHittable(timeout: 15), "the crop screen")
        choose.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 30), "the page shows the photo")
        attach("m0a profile photo")

        change.tap()
        XCTAssertTrue(remove.waitForHittable(timeout: 5), "Remove Photo in the menu")
        attach("m0b photo menu")
        app.buttons["contact-photo-choose"].tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForHittable(timeout: 15), "Choose Photo opens the picker")
        cancel.tap()

        XCTAssertTrue(change.waitForHittable(timeout: 10), "back on the contact page")
        change.tap()
        XCTAssertTrue(remove.waitForHittable(timeout: 5), "Remove Photo in the menu again")
        remove.tap()
        let confirm = detail("contact-photo-confirm-remove", app)
        XCTAssertTrue(confirm.waitForHittable(timeout: 3), "Remove Photo asks first")
        attach("m0c remove asks")
        confirm.tap()
        XCTAssertTrue(photo.waitForNonExistence(timeout: 15), "the photo is gone")
        attach("m0d no photo")
    }

    /// On a contact's page: adds a note with a photo, looks at the photo full screen, replaces it,
    /// removes it and deletes the note.
    @MainActor
    private func addAndRemoveNotePhoto(_ text: String, _ app: XCUIApplication) {
        func reach(_ element: XCUIElement, _ what: String) {
            for _ in 0..<15 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(element.exists && element.isHittable, what)
        }
        let editorText = detail("note-editor-text", app)
        let pick = detail("editor-photo-pick", app)
        let preview = detail("editor-photo", app)
        let remove = app.buttons["editor-photo-remove"]
        func save() {
            app.buttons["Save"].tap()
            XCTAssertTrue(editorText.waitForNonExistence(timeout: 30), "saving closes the note editor")
        }
        reach(app.buttons["Add Note"], "Add Note on the contact page")
        app.buttons["Add Note"].tap()
        XCTAssertTrue(editorText.waitForExistence(timeout: 3), "the note editor opened")
        replaceText(in: editorText, with: text)
        // The rows are behind the keyboard; a scroll closes it.
        nudgeUp(app)
        reach(pick, "Add Photo in the editor")
        pickPhoto(0, pick, app)
        XCTAssertTrue(waitForLabel(preview, "Photo"), "the editor shows the picked photo")
        XCTAssertTrue(remove.exists, "a picked photo can be removed")
        // The keyboard comes back when the picker closes.
        nudgeUp(app)
        attach("m7a note editor with a photo")
        save()

        let row = app.descendants(matching: .any).matching(identifier: "detail-text")
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        let photo = app.buttons["note-photo"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the note's row; delete \"\(text)\" by hand if not")
        reach(photo, "the note's photo")
        XCTAssertTrue(photo.label.hasPrefix("Photo of note, "), "the photo's label: \(photo.label)")
        XCTAssertGreaterThan(photo.frame.minY, row.frame.minY, "the photo is below its note")
        attach("m7b note with a photo")
        photo.tap()
        let full = app.images["photo-viewer-image"]
        XCTAssertTrue(full.waitForExistence(timeout: 10), "a tap opens the photo full screen")
        let width = full.frame.width
        full.doubleTap()
        let wider = NSPredicate { _, _ in MainActor.assumeIsolated { full.frame.width > width * 1.5 } }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wider, object: nil)], timeout: 5), .completed,
                       "a double tap zooms in")
        attach("m7c photo full screen")
        app.buttons["photo-viewer-close"].tap()
        XCTAssertTrue(full.waitForNonExistence(timeout: 5), "Close closes the photo")

        row.tap()
        XCTAssertTrue(editorText.waitForExistence(timeout: 10), "the editor opened the note")
        reach(pick, "Replace Photo in the editor")
        XCTAssertEqual(pick.label, "Replace Photo")
        pickPhoto(1, pick, app)
        XCTAssertTrue(waitForLabel(preview, "Photo"), "the editor shows the new photo")
        attach("m7d replaced photo")
        save()
        XCTAssertTrue(photo.waitForExistence(timeout: 5), "the note shows the new photo")

        row.tap()
        XCTAssertTrue(editorText.waitForExistence(timeout: 10), "the editor opened the note again")
        reach(remove, "Remove Photo in the editor")
        remove.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 3), "the editor shows no photo")
        save()
        XCTAssertTrue(photo.waitForNonExistence(timeout: 5), "the note has no photo")
        attach("m7e note without a photo")

        row.tap()
        XCTAssertTrue(editorText.waitForExistence(timeout: 10), "the editor opened the note to delete it")
        reach(app.buttons["Delete Note"], "Delete Note in the editor")
        app.buttons["Delete Note"].tap()
        let confirm = detail("note-editor-confirm-delete", app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete asks first")
        confirm.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 15), "the note is gone")
    }

    /// Picks a photo in the system's photo picker, which `button` opens. A new simulator has a few.
    @MainActor
    private func pickPhoto(_ index: Int, _ button: XCUIElement, _ app: XCUIApplication) {
        button.tap()
        // The picker's own identifier, and its label in case that changes.
        let photos = app.images.matching(NSPredicate(
            format: "identifier == 'PXGGridLayout-Info' OR (label BEGINSWITH 'Photo,' AND identifier == '')"))
        XCTAssertTrue(photos.element(boundBy: index).waitForExistence(timeout: 15), "the picker shows the simulator's photos")
        // The picker still moves up for a moment, and iOS can drop a tap made then.
        for _ in 0..<5 where photos.firstMatch.exists {
            photos.element(boundBy: index).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            _ = photos.firstMatch.waitForNonExistence(timeout: 3)
        }
        XCTAssertFalse(photos.firstMatch.exists, "a tap on a photo closes the picker")
    }

    /// A photo that still loads, or can't, says so after its label.
    @MainActor
    private func waitForLabel(_ element: XCUIElement, _ label: String, timeout: TimeInterval = 15) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Scrolls the form up by a few rows.
    @MainActor
    private func nudgeUp(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
    }

    /// Switches the Employment History section in Contact Fields, and waits for the server.
    @MainActor
    private func setEmploymentHistory(on: Bool, _ app: XCUIApplication) {
        openSettingsScreen("settings-contact-fields", titled: "Contact Fields", app)
        let toggle = detail("contact-tab-employment_history", app)
        for _ in 0..<8 where !(toggle.exists && toggle.isHittable) { app.swipeUp() }
        let wanted = NSPredicate(format: "value == %@", on ? "1" : "0")
        for _ in 0..<3 where !wanted.evaluate(with: toggle) {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wanted, object: toggle)], timeout: 3)
        }
        XCTAssertTrue(wanted.evaluate(with: toggle), "Employment History \(on ? "on" : "off")")
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 4), "the change landed")
        closeSettingsScreen(app)
    }

    /// Opens Settings from a tab's root and then one of its screens.
    @MainActor
    private func openSettingsScreen(_ link: String, titled title: String, _ app: XCUIApplication) {
        app.buttons["settings-button"].tap()
        let row = detail(link, app)
        XCTAssertTrue(app.buttons["settings-done"].waitForExistence(timeout: 3), "Settings opened")
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 3), "\(title) opened")
    }

    @MainActor
    private func closeSettingsScreen(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let done = app.buttons["settings-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 3), "back on Settings")
        done.tap()
        XCTAssertTrue(app.navigationBars["Contacts"].waitForExistence(timeout: 3), "Done closes Settings")
    }

    /// Never run with a wrong password: Meerkat locks the account from the 5th failure. With
    /// MEERKAT_ALLOW_WRITES=1 it also changes the password in Settings and changes it back (#162).
    @MainActor
    func testPasswordSignIn() throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        guard let username = env["MEERKAT_USERNAME"], let password = env["MEERKAT_PASSWORD"] else {
            throw XCTSkip("Set MEERKAT_USERNAME and MEERKAT_PASSWORD to check password sign-in.")
        }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        replaceText(in: app.textFields["username-field"], with: username)
        paste(password, into: app.secureTextFields["password-field"], app)
        attach("p1 password form")
        tapSignIn(server: url, app)

        // The password account may hold no contacts, so wait for the list screen, not a row.
        let contacts = app.navigationBars["Contacts"]
        let signInError = app.staticTexts["sign-in-error"]
        let deadline = Date.now.addingTimeInterval(60)
        while !contacts.exists && !signInError.exists && Date.now < deadline {
            _ = contacts.waitForExistence(timeout: 1)
        }
        if signInError.exists {
            attach("p sign-in failed")
            XCTFail("Password sign-in failed: \(signInError.label)")
            return
        }
        XCTAssertTrue(contacts.exists, "signed in to the contact list")
        dismissSavePasswordPrompt(app)
        attach("p3 contact list")

        if env["MEERKAT_ALLOW_WRITES"] == "1" {
            // Fixed, so that a person can sign in after a run that stopped between the two changes.
            let suffix = " moorcat-ui-test"
            guard changePassword(from: password, to: password + suffix, app, ifItFails: """
                The password is MEERKAT_PASSWORD, or MEERKAT_PASSWORD followed by "\(suffix)" if the change \
                landed. Change it back by hand.
                """) else { return }
            guard changePassword(from: password + suffix, to: password, app, ifItFails: """
                The password is MEERKAT_PASSWORD followed by "\(suffix)", or MEERKAT_PASSWORD if the change \
                back landed. Change it back by hand.
                """) else { return }
        }

        signOut(app)
        XCTAssertTrue(serverField.waitForExistence(timeout: 5), "signed out")
        XCTAssertFalse(detail("sign-in-notice", app).waitForExistence(timeout: 5),
                       "the token was revoked: no notice to delete it by hand")
        attach("p6 signed out")
    }

    /// Opens the browser as a user does, and approves the sign-in from the test while the browser is up
    /// (#145). The app must sign in and close the browser.
    @MainActor
    func testBrowserSignIn() async throws {
        let env = ProcessInfo.processInfo.environment.filter { !$0.value.isEmpty }
        let url = try XCTUnwrap(env["MEERKAT_URL"], "Run with make live-ui-test and MEERKAT_URL set.")
        let token = try XCTUnwrap(env["MEERKAT_TOKEN"], "Run with make live-ui-test and MEERKAT_TOKEN set.")
        guard let username = env["MEERKAT_USERNAME"], let password = env["MEERKAT_PASSWORD"] else {
            throw XCTSkip("Set MEERKAT_USERNAME and MEERKAT_PASSWORD to check browser sign-in.")
        }
        guard try await isMeerkat2(url, token) else { throw XCTSkip("This server is older than Meerkat 2.0.") }

        let app = XCUIApplication()
        app.launch()
        let serverField = app.textFields["server-field"]
        if !serverField.waitForExistence(timeout: 5) {
            signOut(app)
            XCTAssertTrue(serverField.waitForExistence(timeout: 5), "sign-in form after sign-out")
        }
        replaceText(in: serverField, with: url)
        attach("b1 sign-in form")
        startBrowserSignIn(server: url, app)
        let code = app.staticTexts["device-user-code"]
        guard code.waitForExistence(timeout: 30) else {
            attach("b no sheet")
            XCTFail("the sheet with the code opened")
            return
        }
        XCTAssertTrue(app.staticTexts["device-sign-in-waiting"].exists, "the sheet says that it waits")
        attach("b2 code")
        app.buttons["device-sign-in-cancel"].tap()
        XCTAssertTrue(code.waitForNonExistence(timeout: 5), "Cancel closes the sheet")
        XCTAssertTrue(serverField.exists, "Cancel leaves the sign-in form")

        startBrowserSignIn(server: url, app)
        XCTAssertTrue(code.waitForExistence(timeout: 30), "the sheet opens again")
        let shown = code.label
        openBrowser(app)
        // "Close" is the browser's own Cancel button. The label "Cancel" also finds the sheet's button below.
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 5), "Cancel closes the browser")
        XCTAssertTrue(app.staticTexts["device-sign-in-waiting"].exists, "the sheet still waits")
        openBrowser(app)
        let page = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == 'Meerkat CRM'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20), "the browser shows a page of Meerkat")
        attach("b3 browser")
        try await approve(shown, server: url, username: username, password: password)

        XCTAssertTrue(app.navigationBars["Contacts"].waitForExistence(timeout: 60), "signed in to the contact list")
        XCTAssertTrue(app.webViews.firstMatch.waitForNonExistence(timeout: 5), "the app closed the browser")
        XCTAssertFalse(code.exists, "the sheet is gone")
        attach("b4 contact list")

        signOut(app)
        XCTAssertTrue(serverField.waitForExistence(timeout: 5), "signed out")
        XCTAssertFalse(detail("sign-in-notice", app).waitForExistence(timeout: 5),
                       "the token was revoked: no notice to delete it by hand")
    }

    /// The first circle in the open contact filter menu. SwiftUI gives its items no identifier; the first
    /// circle is the item under All Contacts.
    @MainActor
    private func firstCircle(under all: XCUIElement, _ app: XCUIApplication) -> XCUIElement? {
        let top = all.frame
        return app.buttons.allElementsBoundByIndex
            .filter { $0.frame.minX == top.minX && $0.frame.minY > top.minY }
            .min { $0.frame.minY < $1.frame.minY }
    }

    /// Only Meerkat 2.0 sends `hidden_contact_tabs` (ADR-0023).
    @MainActor
    private func isMeerkat2(_ url: String, _ token: String) async throws -> Bool {
        var request = URLRequest(url: try XCTUnwrap(URL(string: url)).appending(path: "api/v1/users/me"))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        let me = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return me?["hidden_contact_tabs"] != nil
    }

    private struct BirthdayFilterBody: Codable, Equatable {
        let mode: String
        let circles: [String]
    }

    /// The account's birthday filter, after it is set to `body` if there is one.
    @MainActor
    private func birthdayFilter(_ url: String, _ token: String, set body: BirthdayFilterBody? = nil) async throws
        -> BirthdayFilterBody {
        var request = URLRequest(url: try XCTUnwrap(URL(string: url)).appending(path: "api/v1/users/birthday-circle-filter"))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "PATCH"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(BirthdayFilterBody.self, from: data)
    }

    @MainActor
    private func startBrowserSignIn(server url: String, _ app: XCUIApplication) {
        let button = app.buttons["browser-sign-in-button"]
        // At accessibility text sizes the button starts below the screen.
        for _ in 0..<4 where !(button.exists && button.isHittable) { app.swipeUp() }
        XCTAssertTrue(button.waitForHittable(timeout: 5), "the form offers a browser sign-in")
        button.tap()
        confirmUnencrypted(server: url, app)
    }

    /// Approves as Meerkat's web page does, with a password session. Never type or paste the password into
    /// the page: a UI test can't read a web field back, and Command-V can also type a "v" there. That sends a
    /// wrong password, and Meerkat locks the account from the 5th.
    @MainActor
    private func approve(_ code: String, server url: String, username: String, password: String) async throws {
        let api = try XCTUnwrap(URL(string: url)).appending(path: "api/v1")
        // The session keeps the cookie that the login gives.
        let session = URLSession(configuration: .ephemeral)
        for (path, body) in [("login", ["identifier": username, "password": password]),
                             ("device-auth/approve", ["user_code": code])] {
            var request = URLRequest(url: api.appending(path: path))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
            let (_, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            guard status == 200 else { throw NotApproved(description: "POST \(path) answered \(status ?? 0)") }
        }
    }

    private struct NotApproved: Error, CustomStringConvertible { let description: String }

    /// iOS asks first whether the app may use the site to sign in.
    @MainActor
    private func openBrowser(_ app: XCUIApplication) {
        app.buttons["open-browser-button"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Continue"]
        XCTAssertTrue(allow.waitForExistence(timeout: 5), "iOS asks before it opens the browser")
        allow.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 15), "the browser opened")
    }

    /// Changes the password through Settings, from the Contacts tab's root and back to it. `state`
    /// tells which password the account may have after a failure.
    @MainActor
    private func changePassword(from old: String, to new: String, _ app: XCUIApplication,
                                ifItFails state: String) -> Bool {
        app.buttons["settings-button"].tap()
        let row = app.buttons["change-password-button"]
        guard row.waitForExistence(timeout: 3), row.waitForHittable(timeout: 3) else {
            XCTFail("Change Password in Settings. \(state)")
            return false
        }
        row.tap()
        let save = app.buttons["change-password-save"]
        guard save.waitForExistence(timeout: 3) else {
            attach("p4 no change password sheet")
            XCTFail("the Change Password sheet opened. \(state)")
            return false
        }
        for (field, text) in [("current-password-field", old), ("new-password-field", new), ("confirm-password-field", new)] {
            paste(text, into: app.secureTextFields[field], app)
        }
        attach("p4 change password sheet")
        guard save.isEnabled else {
            XCTFail("Save is on once the fields are filled. \(state)")
            return false
        }
        save.tap()
        let done = app.alerts["Password Changed"]
        guard done.waitForExistence(timeout: 40) else {
            attach("p5 password not changed")
            let error = app.staticTexts["change-password-error"]
            XCTFail("The change failed: \(error.exists ? error.label : "no error shown"). \(state)")
            return false
        }
        attach("p5 password changed")
        done.buttons["OK"].tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5), "OK closes the sheet")
        dismissSavePasswordPrompt(app)
        app.buttons["settings-done"].tap()
        XCTAssertTrue(app.navigationBars["Contacts"].waitForExistence(timeout: 3), "Done closes Settings")
        return true
    }

    /// iOS offers to save the password about 5 s after a password sign-in, and the prompt takes the
    /// next tap. The button exists while the prompt still fades in, and iOS can drop a tap made
    /// then, so this taps until the prompt is gone (#138).
    @MainActor
    private func dismissSavePasswordPrompt(_ app: XCUIApplication) {
        let notNowButtons = [XCUIApplication(bundleIdentifier: "com.apple.springboard"), app].map { $0.buttons["Not Now"] }
        let deadline = Date.now.addingTimeInterval(12)
        while !notNowButtons.contains(where: \.exists) && Date.now < deadline {
            _ = notNowButtons[0].waitForExistence(timeout: 1)
        }
        guard let notNow = notNowButtons.first(where: \.exists) else { return }
        attach("p2 save password prompt")
        for _ in 0..<3 where notNow.exists {
            notNow.tap()
            if notNow.waitForNonExistence(timeout: 3) { return }
        }
        XCTAssertFalse(notNow.exists, "Not Now closes the Save Password prompt")
    }

    @MainActor
    private func openFirstContact(_ app: XCUIApplication, rows: XCUIElementQuery,
                                  showing element: XCUIElement) -> Bool {
        for index in 0..<min(rows.count, 12) {
            rows.element(boundBy: index).tap()
            if element.waitForExistence(timeout: 2) { return true }
            // Only go back from a contact page: on Contacts, the first bar button is no Back button.
            if !app.navigationBars["Contacts"].exists {
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
        }
        return false
    }

    /// Opens contacts from the top of the list until one shows the element, scrolling each page
    /// because a List builds only the rows on screen.
    @MainActor
    private func openContact(_ app: XCUIApplication, rows: XCUIElementQuery, showing element: XCUIElement) -> Bool {
        for index in 0..<min(rows.count, 12) {
            rows.element(boundBy: index).tap()
            _ = app.navigationBars.firstMatch.waitForExistence(timeout: 2)
            scrollTo(element, app)
            if element.exists && element.isHittable { return true }
            backToList(app)
        }
        return false
    }

    /// Opens contacts down the list, by row label, until one builds every element somewhere on its
    /// page. A List builds only the rows on screen, so each page is swiped through.
    @MainActor
    private func openContactByLabel(_ app: XCUIApplication, rows: XCUIElementQuery,
                                    showing elements: XCUIElement...) -> Bool {
        var tried = Set<String>()
        // The search field and the tab bar float over rows; a tap there lands on them instead.
        let search = app.searchFields.firstMatch
        let tabBar = app.tabBars.firstMatch
        func reachable(_ row: XCUIElement) -> Bool {
            row.isHittable && [search, tabBar].allSatisfy { !$0.exists || !row.frame.intersects($0.frame) }
        }
        for _ in 0..<15 {
            let labels = rows.allElementsBoundByIndex.filter(reachable).map(\.label)
            for label in labels where !tried.contains(label) {
                // Coming back from a contact can shift the list, so a label read earlier may be gone.
                let row = rows.matching(NSPredicate(format: "label == %@", label)).firstMatch
                guard row.exists && reachable(row) else { continue }
                tried.insert(label)
                row.tap()
                _ = app.navigationBars.firstMatch.waitForExistence(timeout: 2)
                var seen = elements.map(\.exists)
                for _ in 0..<8 where seen.contains(false) {
                    app.collectionViews.firstMatch.swipeUp()
                    seen = zip(seen, elements).map { $0 || $1.exists }
                }
                if !seen.contains(false) { return true }
                backToList(app)
            }
            app.collectionViews.firstMatch.swipeUp()
        }
        return false
    }

    /// Opens contacts from the top of the list, scrolling, until one has every kind of link. The
    /// list is walked by row label, not position, so it works on any seeded server.
    @MainActor
    private func openContactWithLinks(_ app: XCUIApplication, rows: XCUIElementQuery, website: XCUIElement) -> Bool {
        var tried = Set<String>()
        for _ in 0..<8 {
            let labels = rows.allElementsBoundByIndex.filter(\.isHittable).map(\.label)
            for label in labels where tried.insert(label).inserted {
                rows.matching(NSPredicate(format: "label == %@", label)).firstMatch.tap()
                let call = detail("detail-call", app)
                if call.waitForExistence(timeout: 3), detail("detail-mail", app).exists, detail("detail-map", app).exists {
                    scrollTo(website, app)
                    if website.exists {
                        app.collectionViews.firstMatch.swipeDown()
                        return true
                    }
                }
                backToList(app)
            }
            app.collectionViews.firstMatch.swipeUp()
        }
        return false
    }

    /// Scrolls the page down until the element is on screen, up to five swipes: enough to reach the
    /// jobs on a page that shows its empty fields.
    @MainActor
    private func scrollTo(_ element: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<5 where !(element.exists && element.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
    }

    @MainActor
    private func backToList(_ app: XCUIApplication) {
        backToRoot("Contacts", app)
    }

    @MainActor
    private func signOut(_ app: XCUIApplication) {
        // A relaunch can restore another tab, which has no Settings button.
        selectTab("Contacts", app)
        backToRoot("Contacts", app)
        app.buttons["settings-button"].tap()
        let signOut = app.buttons["sign-out-button"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 3), "Sign Out in Settings")
        signOut.tap()
    }
}
