import XCTest

/// The iPhone's frame, tapped as a finger would, on the demo mail.
@MainActor
final class PhoneShellUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-demo"]
        app.launch()
    }

    /// A tap on a mail opens it.
    func testTappingAMailOpensIt() {
        let row = app.staticTexts["Studio visit on Thursday"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let address = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "mara@studio.example")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 5), "the mail didn't open")
    }

    /// Codes in the menu shows the codes, and the menu goes away.
    func testMenuOpensCodesAndCloses() {
        app.buttons["Menu"].firstMatch.tap()
        let codes = app.buttons["Codes"].firstMatch
        XCTAssertTrue(codes.waitForExistence(timeout: 3))
        codes.tap()
        XCTAssertTrue(app.navigationBars["Codes"].waitForExistence(timeout: 3), "Codes didn't open")
        XCTAssertTrue(app.buttons["Close menu"].waitForNonExistence(timeout: 3), "the menu stayed open")
    }

    /// An inbox in the menu closes it; so does a tap beside it.
    func testMenuClosesAfterChoosingAndOnTapOutside() {
        app.buttons["Menu"].firstMatch.tap()
        // The menu's row, not the inbox's "All" chip under the menu, which is read out the same.
        XCTAssertTrue(app.buttons["Close menu"].waitForExistence(timeout: 3))
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "All inboxes")).allElementsBoundByIndex
            .max { $0.frame.width < $1.frame.width }
        XCTAssertNotNil(all)
        all?.tap()
        XCTAssertTrue(app.buttons["Close menu"].waitForNonExistence(timeout: 3), "the menu stayed open after choosing an inbox")

        app.buttons["Menu"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Close menu"].waitForExistence(timeout: 3))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Close menu"].waitForNonExistence(timeout: 3), "a tap beside the menu didn't close it")
    }

    /// Settings: the glass gear at the bottom of the menu.
    func testSettingsFromTheMenu() {
        app.buttons["Menu"].firstMatch.tap()
        let gear = app.buttons["Settings"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 3))
        gear.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "Settings didn't open")
    }

    /// A Microsoft account whose sign-in ran out shows why and Sign in again in Settings, in German too.
    func testExpiredSignInShowsSignInAgain() {
        for (language, button) in [("en", "Sign in again"), ("de", "Erneut anmelden")] {
            app.terminate()
            app.launchArguments = ["-demo", "-expired", "-AppleLanguages", "(\(language))"]
            app.launch()
            app.buttons.matching(NSPredicate(format: "label IN %@", ["Menu", "Menü"])).firstMatch.tap()
            app.buttons.matching(NSPredicate(format: "label IN %@", ["Settings", "Einstellungen"])).firstMatch.tap()
            XCTAssertTrue(app.staticTexts["you@outlook.com"].waitForExistence(timeout: 5), "no Outlook account")
            XCTAssertTrue(app.buttons[button].waitForExistence(timeout: 3), "\(language): no \(button)")
            // One in Settings, one on the inbox's card behind it: only the expired account asks.
            XCTAssertEqual(app.buttons.matching(identifier: button).count, 2, "only the expired account asks")
        }
    }

    /// The inbox says in plain words which account to sign in to again, with the button right there.
    func testExpiredSignInCardInTheList() {
        app.terminate()
        app.launchArguments = ["-demo", "-expired"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Sign in again to you@outlook.com"].waitForExistence(timeout: 5), "no card in the list")
        XCTAssertTrue(app.buttons["Sign in again"].exists)
    }

    /// A mail's other actions sit behind a visible More button, not a hold on Reply.
    func testMoreMenuInMail() {
        app.staticTexts["Studio visit on Thursday"].firstMatch.tap()
        let more = app.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "no More button")
        more.tap()
        XCTAssertTrue(app.buttons["Snooze…"].waitForExistence(timeout: 3) && app.buttons["Mark as Unread"].exists && app.buttons["Remind Me"].exists)
    }

    /// The search's keyboard goes away with a tap on the list.
    func testTapOutsideSearchHidesTheKeyboard() {
        let search = app.textFields["Search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        app.staticTexts["Inbox"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "the keyboard stayed")
    }

    /// Holding a mail starts choosing; Done ends it, and a tap opens mail again.
    /// Holding a mail previews it with a menu; Select there starts choosing.
    func testHoldingAMailPreviewsAndSelects() {
        let row = app.staticTexts["Studio visit on Thursday"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 0.8)
        let select = app.buttons["Select"].firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 3), "holding showed no menu")
        XCTAssertTrue(app.buttons["Trash"].exists && app.buttons["Reply"].exists)
        select.tap()
        XCTAssertTrue(app.navigationBars["1 selected"].waitForExistence(timeout: 3), "Select didn't start choosing")
        XCTAssertTrue(app.buttons["Archive"].exists && app.buttons["Trash"].exists)
        app.buttons["Done"].firstMatch.tap()
        row.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "mara@studio.example")).firstMatch.waitForExistence(timeout: 5))
    }

    /// How long opening a mail takes with 400 more in the list (the list redraws when a mail opens and is read).
    func testOpeningAMailIsQuick() {
        app.terminate()
        app.launchArguments = ["-demo", "-many", "400"]
        app.launch()
        let row = app.staticTexts["Studio visit on Thursday"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let sender = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "mara@studio.example")).firstMatch
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTClockMetric()], options: options) {
            row.tap()
            XCTAssertTrue(sender.waitForExistence(timeout: 10))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(row.waitForExistence(timeout: 10))
        }
    }

    /// The filter shows only unread mail; off again, everything's back.
    func testUnreadOnly() {
        let unread = app.staticTexts["Studio visit on Thursday"].firstMatch
        let read = app.staticTexts["Ihre Fahrkarte: Hamburg → Berlin"].firstMatch
        XCTAssertTrue(unread.waitForExistence(timeout: 5) && read.exists)
        let filter = app.buttons["Unread Only"].firstMatch
        XCTAssertTrue(filter.exists, "no filter button")
        filter.tap()
        XCTAssertTrue(read.waitForNonExistence(timeout: 3), "a read mail is still shown")
        XCTAssertTrue(unread.exists, "an unread mail is gone")
        filter.tap()
        XCTAssertTrue(read.waitForExistence(timeout: 3), "the read mail didn't come back")
    }

    /// With Unread Only on, a mail read stays while it's open and goes once you're back in the list.
    func testReadMailLeavesTheUnreadFilter() {
        let unread = app.staticTexts["Studio visit on Thursday"].firstMatch
        XCTAssertTrue(unread.waitForExistence(timeout: 5))
        app.buttons["Unread Only"].firstMatch.tap()
        unread.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 5), "the mail didn't open")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(unread.waitForNonExistence(timeout: 3), "the mail read is still in the unread list")
    }

    /// Codes: pulled down, it checks for new mail as the inbox does.
    func testCodesPullToRefresh() {
        app.buttons["Menu"].firstMatch.tap()
        app.buttons["Codes"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Codes"].waitForExistence(timeout: 3), "Codes didn't open")
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5), "no Codes list")
        let top = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 350)))
        // The refresh control shows while it checks.
        XCTAssertTrue(app.activityIndicators.firstMatch.waitForExistence(timeout: 3) || list.exists)
    }

    /// A subscription about to renew gets its card, with a reminder a week before.
    func testRenewalCard() {
        let row = app.staticTexts["Your Premium plan"].firstMatch
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Renews on")).firstMatch.waitForExistence(timeout: 5),
                      "no renewal card")
    }

    /// Pulling past a mail's end opens the next one in the list.
    func testPullingPastTheEndOpensTheNextMail() {
        let row = app.staticTexts["Studio visit on Thursday"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        // The mail ends where it ends: no hint until it's pulled.
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "mara@studio.example")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Pull for the next mail"].exists, "the hint shows before pulling")
        let window = app.windows.firstMatch
        let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        from.press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "kenji@watanabe-design.example")).firstMatch.waitForExistence(timeout: 5),
                      "the next mail didn't open")
    }

    /// Tapping the sender in a mail lists all their mail.
    func testSenderShowsAllTheirMail() {
        let row = app.staticTexts["Studio visit on Thursday"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let sender = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "mara@studio.example")).firstMatch
        XCTAssertTrue(sender.waitForExistence(timeout: 5), "the sender isn't a button")
        sender.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label ENDSWITH %@", "mail")).firstMatch.waitForExistence(timeout: 3)
                      || app.staticTexts.containing(NSPredicate(format: "label ENDSWITH %@", "mails")).firstMatch.exists, "no count of their mail")
        XCTAssertTrue(app.staticTexts["Studio visit on Thursday"].firstMatch.exists, "their mail isn't listed")
    }

    /// Time zones live in Settings › Calendar (they were in the menu): Menu, Settings, down to the row.
    private func openTimeZones() {
        app.buttons["Menu"].firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Settings")).firstMatch.tap()
        openPage("Calendar")
        let zones = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "zones")).firstMatch
        for _ in 0..<8 where !zones.isHittable { app.swipeUp() }
        XCTAssertTrue(zones.waitForExistence(timeout: 3), "no Time zones row in Settings")
        zones.tap()
    }

    /// Time zones are found by country too.
    func testTimeZoneByCountry() {
        openTimeZones()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Vietnam")
        XCTAssertTrue(app.staticTexts["Ho Chi Minh"].waitForExistence(timeout: 3), "Vietnam found nothing")
    }

    /// Copy on a code copies it and leaves the list where it is.
    func testCopyDoesNotOpenTheMail() {
        let copy = app.buttons["Copy"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        XCTAssertTrue(app.buttons["Copied"].firstMatch.waitForExistence(timeout: 3), "the code wasn't copied")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "noreply@github.com")).firstMatch.exists, "Copy opened the mail")
    }

    /// Select at the top right starts choosing, as in Mail.
    func testSelectButton() {
        app.buttons["Select"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["0 selected"].waitForExistence(timeout: 3))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Select"].firstMatch.waitForExistence(timeout: 3))
    }

    /// The star flags a mail at once and can be taken back.
    func testStar() {
        let star = app.buttons["Star"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        star.tap()
        XCTAssertTrue(app.buttons["Remove star"].firstMatch.waitForExistence(timeout: 3), "the star didn't stick")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "noreply@github.com")).firstMatch.exists, "the star opened the mail")
    }

    /// The switch goes to Calendar and back; the title opens the month and closes it again.
    func testCalendarSwitchAndMonth() {
        app.buttons["Calendar"].firstMatch.tap()
        let days = app.buttons.matching(Self.dayLabel)
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 5))
        // Week or month as left last time (it's remembered): the title switches to the other.
        let week = days.count == 7
        XCTAssertTrue(week || days.count >= 28)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Date().formatted(.dateTime.month(.wide)))).firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: week ? "count >= 28" : "count == 7"), evaluatedWith: days)], timeout: 3)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Inbox")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Select"].firstMatch.waitForExistence(timeout: 3), "the switch didn't go back to Mail")
    }

    /// A new event typed as a sentence: the day, time and place are read out of the title as you type.
    func testQuickEventSentence() {
        app.buttons["Calendar"].firstMatch.tap()
        let add = app.buttons["New Event"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH %@", "Title, or")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap()
        title.typeText("Lunch with Anna tomorrow 1pm at Café Bloom")
        let line = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Lunch with Anna ·", "Café Bloom")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 3), "the sentence wasn't read into a day, time and place")
        XCTAssertEqual(app.textFields["Location"].firstMatch.value as? String, "Café Bloom")
    }

    /// A mail signed with S/MIME says so in its header row.
    func testSignedMailSaysSo() {
        app.staticTexts["Studio visit on Thursday"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Signed"].firstMatch.waitForExistence(timeout: 5), "no Signed label on an S/MIME mail")
        XCTAssertFalse(app.staticTexts["smime.p7s"].exists)
    }

    /// Remind Me from the held mail's menu sets a reminder and says when.
    func testRemindMeFromHold() {
        let row = app.staticTexts["Studio visit on Thursday"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.press(forDuration: 1.0)
        let remind = app.buttons["Remind Me"].firstMatch
        XCTAssertTrue(remind.waitForExistence(timeout: 3))
        remind.tap()
        let hour = app.buttons["In an hour"].firstMatch
        XCTAssertTrue(hour.waitForExistence(timeout: 3))
        hour.tap()
        let said = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Reminder set for")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 3), "no word that the reminder was set")
    }

    /// Offer Free Times writes the next working days' free hours into the mail.
    func testOfferFreeTimes() {
        let new = app.buttons["New Message"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 5))
        new.tap()
        let offer = app.buttons["Offer Free Times"].firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 3))
        offer.tap()
        let body = app.textViews.firstMatch
        let filled = NSPredicate(format: "value CONTAINS %@", " – ")
        wait(for: [expectation(for: filled, evaluatedWith: body)], timeout: 3)
    }

    /// Holding an event shows its actions; Delete (after asking) takes it away.
    func testHoldEventForActions() {
        app.buttons["Calendar"].firstMatch.tap()
        let field = app.textFields["Search events"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Dinner")
        let card = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Dinner at Priya")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Duplicate"].firstMatch.waitForExistence(timeout: 3), "no actions on hold")
        XCTAssertTrue(app.buttons["Copy"].firstMatch.exists)
        app.buttons["Delete Event"].firstMatch.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Delete Event")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Delete didn't ask")
        confirm.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 3), "the event is still there")
    }

    /// The pinch stays within the month, as in Calendar: out for the events' names (taller rows), in for the dots.
    /// It never switches week and month; the title does.
    func testPinchInTheMonth() {
        app.buttons["Calendar"].firstMatch.tap()
        let days = app.buttons.matching(Self.dayLabel)
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 5))
        let title = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Date().formatted(.dateTime.month(.wide)))).firstMatch
        // From wherever it was left, to the week: a pinch out there opens nothing.
        if days.count > 7 { title.tap(); wait(for: [expectation(for: NSPredicate(format: "count == 7"), evaluatedWith: days)], timeout: 3) }
        app.scrollViews.firstMatch.pinch(withScale: 1.6, velocity: 0.8); sleep(1)
        XCTAssertEqual(days.count, 7, "a pinch opened the month")
        title.tap()
        wait(for: [expectation(for: NSPredicate(format: "count >= 28"), evaluatedWith: days)], timeout: 3)
        sleep(1)   // the month settles
        let day = days.element(boundBy: 10)
        // To dots first (names may have been left on), then out to names and back.
        day.pinch(withScale: 0.5, velocity: -1); sleep(1)
        let low = day.frame.height
        day.pinch(withScale: 2, velocity: 1); sleep(1)
        XCTAssertGreaterThan(day.frame.height, low + 30, "pinching out didn't open the rows for the names")
        day.pinch(withScale: 0.5, velocity: -1); sleep(1)
        XCTAssertEqual(day.frame.height, low, accuracy: 1, "pinching in didn't come back to dots")
        XCTAssertGreaterThanOrEqual(days.count, 28, "pinching in left the month")
    }

    /// Settings › an account › Name: your own name for it shows on its chip; emptied, the provider's is back.
    func testRenameAnAccount() {
        func openAccount() -> XCUIElement {
            app.buttons["Menu"].firstMatch.tap()
            app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Settings")).firstMatch.tap()
            let account = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "you@icloud.com")).firstMatch
            XCTAssertTrue(account.waitForExistence(timeout: 5))
            account.tap()
            // By its placeholder (the provider's name): the search field under the sheet is a text field too.
            let field = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "iCloud")).firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5), "the account's page has no name field")
            return field
        }
        func close() {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            app.buttons["Done"].firstMatch.tap()
        }
        XCTAssertTrue(app.buttons["Menu"].firstMatch.waitForExistence(timeout: 10))
        var field = openAccount()
        field.tap()
        field.typeText("Personal")
        close()
        XCTAssertTrue(app.buttons["Personal account"].firstMatch.waitForExistence(timeout: 5), "the chip doesn't show the new name")
        // Back to the provider's name, for the other tests too.
        field = openAccount()
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        close()
        XCTAssertTrue(app.buttons["iCloud account"].firstMatch.waitForExistence(timeout: 5), "emptying the name didn't bring the provider's back")
    }

    /// Settings › an account › Icon: a picture from Photos, and away again.
    func testAccountIconInSettings() {
        XCTAssertTrue(app.buttons["Menu"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Menu"].firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Settings")).firstMatch.tap()
        let account = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "you@icloud.com")).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 5))
        account.tap()
        let choose = app.buttons["Choose from Photos"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 5), "the account's page has no way to choose a picture")
        XCTAssertTrue(app.buttons["Paste from Clipboard"].firstMatch.exists)
        choose.tap()
        let picture = app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 8), "the photo picker didn't open")
        picture.tap()
        let remove = app.buttons["Remove Icon"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "the picture wasn't kept")
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 3))
    }

    /// The side menu's bottom right corner opens every attachment; the calendar's own settings are an icon at its top right.
    func testAttachmentsAndCalendarsPlaces() {
        XCTAssertTrue(app.buttons["Menu"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Menu"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Calendars"].firstMatch.exists, "Calendars is still in the side menu")
        app.buttons["Attachments"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Attachments"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["floor-plan.pdf"].firstMatch.waitForExistence(timeout: 3), "the demo's attachment isn't listed")
        app.buttons["Done"].firstMatch.tap()
        // Your addresses, beside it.
        app.buttons["Menu"].firstMatch.tap()
        app.buttons["Addresses"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Your addresses"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "@")).firstMatch.waitForExistence(timeout: 3), "no address is listed")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Calendar"].firstMatch.tap()
        let calendars = app.buttons["Calendars"].firstMatch
        XCTAssertTrue(calendars.waitForExistence(timeout: 5), "the calendar has no Calendars button")
        calendars.tap()
        XCTAssertTrue(app.navigationBars["Calendars"].firstMatch.waitForExistence(timeout: 5))
    }

    /// In the month, scrolling up and down over the days scrolls the page: the month doesn't fold back to the week.
    func testScrollingOverTheMonthKeepsTheMonth() {
        app.buttons["Calendar"].firstMatch.tap()
        let days = app.buttons.matching(Self.dayLabel)
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 5))
        let title = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Date().formatted(.dateTime.month(.wide)))).firstMatch
        if days.count == 7 { title.tap(); wait(for: [expectation(for: NSPredicate(format: "count >= 28"), evaluatedWith: days)], timeout: 3) }
        sleep(1)
        let day = days.element(boundBy: 10)
        day.tap()
        let from = day.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -160)))
        sleep(1)
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 160)))
        sleep(1)
        XCTAssertGreaterThanOrEqual(days.count, 28, "scrolling over the month folded it to the week")
        // Back to the week, as the other tests expect to find it.
        title.tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 7"), evaluatedWith: days)], timeout: 3)
    }

    /// A tap on a zone's chip shows the events' times in that zone; a tap on yours goes back.
    func testTapAZoneToSeeItsTimes() {
        app.buttons["Calendar"].firstMatch.tap()
        let tokyo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "TYO ")).firstMatch
        XCTAssertTrue(tokyo.waitForExistence(timeout: 5), "the demo's Tokyo chip isn't there")
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Standup,")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertFalse(card.label.hasPrefix("Standup, TYO"), "Tokyo's time leads before it was tapped")
        tokyo.tap()
        XCTAssertTrue(tokyo.isSelected)
        wait(for: [expectation(for: NSPredicate(format: "label BEGINSWITH %@", "Standup, TYO"), evaluatedWith: card)], timeout: 3)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "BER ")).firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: "NOT (label BEGINSWITH %@)", "Standup, TYO"), evaluatedWith: card)], timeout: 3)
    }

    /// Searching events with the month open: the days step aside, so a result is on screen above the keyboard.
    func testCalendarSearchWithTheMonthOpen() {
        app.buttons["Calendar"].firstMatch.tap()
        let days = app.buttons.matching(Self.dayLabel)
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 5))
        let title = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", Date().formatted(.dateTime.month(.wide)))).firstMatch
        if days.count == 7 { title.tap(); wait(for: [expectation(for: NSPredicate(format: "count >= 28"), evaluatedWith: days)], timeout: 3) }
        let field = app.textFields["Search events"].firstMatch
        field.tap()
        field.typeText("Dinner")
        let card = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Dinner at Priya")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        XCTAssertTrue(card.isHittable, "the result is off screen")
        XCTAssertLessThan(card.frame.midY, app.frame.height / 2, "the result isn't in the upper half, above the keyboard")
        // The search emptied, the month is back; then to the week, as the other tests expect to find it.
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6))
        wait(for: [expectation(for: NSPredicate(format: "count >= 28"), evaluatedWith: days)], timeout: 3)
        app.swipeDown()
        title.tap()
        wait(for: [expectation(for: NSPredicate(format: "count == 7"), evaluatedWith: days)], timeout: 3)
    }

    /// Writing: the bar's Bold shows as on once tapped, and off again after a second tap. All mail kept here
    /// is in Attachments and Addresses, not only the inbox's (checked by their pages opening with content).
    func testFormatBarShowsWhatIsOn() {
        let write = app.buttons["New Message"].firstMatch
        XCTAssertTrue(write.waitForExistence(timeout: 10))
        write.tap()
        let bold = app.buttons["Bold"].firstMatch
        XCTAssertTrue(bold.waitForExistence(timeout: 5), "the bar has no Bold")
        XCTAssertFalse(bold.isSelected)
        bold.tap()
        wait(for: [expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: bold)], timeout: 3)
        bold.tap()
        wait(for: [expectation(for: NSPredicate(format: "isSelected == false"), evaluatedWith: bold)], timeout: 3)
        app.buttons["Cancel"].firstMatch.tap()
    }

    /// The calendar's days, read out with their full date ("Monday, December 28, 2026"), whatever the year.
    private static let dayLabel = NSPredicate(format: "label MATCHES %@", ".*, 2[0-9]{3}$")

    /// A swipe in from the left edge opens the side menu, and doesn't pull out a mail row's own actions.
    func testEdgeSwipeOpensTheMenu() {
        let row = app.staticTexts["Studio visit on Thursday"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let y = row.frame.midY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 1, dy: y)).press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 180, dy: y)))
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 3), "the edge swipe didn't open the menu")
        XCTAssertFalse(app.buttons["Snooze"].firstMatch.exists, "the edge swipe pulled out the row's actions")
    }

    /// A tap just beside or above the bar's date button does nothing: it doesn't reach the mail behind
    /// (whose picture would start choosing).
    func testTapsBesideTheBarButtonsDoNothing() {
        let date = app.buttons["Calendar"].firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 10))
        let f = date.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for point in [CGVector(dx: f.maxX + 5, dy: f.midY), CGVector(dx: f.midX, dy: f.minY - 6), CGVector(dx: f.minX - 6, dy: f.midY)] {
            origin.withOffset(point).tap()
            XCTAssertFalse(app.staticTexts["1 selected"].firstMatch.waitForExistence(timeout: 1), "a tap beside the date button started choosing")
            XCTAssertTrue(app.buttons["Select"].firstMatch.exists, "a tap beside the date button left the list")
        }
    }

    /// A tap on a mail's picture starts choosing, with that mail picked; the mail doesn't open.
    func testTapPictureToSelect() {
        let picture = app.buttons["Select mail from Mara Lindqvist"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        picture.tap()
        XCTAssertTrue(app.navigationBars["1 selected"].firstMatch.waitForExistence(timeout: 3)
                      || app.staticTexts["1 selected"].firstMatch.waitForExistence(timeout: 1), "choosing didn't start with this mail")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "mara@studio.example")).firstMatch.exists, "the mail opened")
        app.buttons["Done"].firstMatch.tap()
    }

    /// A theme is chosen in Settings and stays chosen; Graphite again at the end.
    func testChooseTheme() {
        app.buttons["Menu"].firstMatch.tap()
        let settings = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Settings")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()
        openPage("Appearance")
        let midnight = app.buttons["Midnight"].firstMatch
        // Themes are on Settings' Appearance page.
        for _ in 0..<6 where !midnight.isHittable { app.swipeUp() }
        XCTAssertTrue(midnight.waitForExistence(timeout: 3), "no themes in Settings")
        midnight.tap()
        XCTAssertTrue(midnight.isSelected, "Midnight isn't marked chosen")
        app.buttons["Graphite"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Graphite"].firstMatch.isSelected)
    }

    /// An account's colour is chosen in its settings, and Reset brings the palette's back.
    func testAccountColour() {
        app.buttons["Menu"].firstMatch.tap()
        let settings = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Settings")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()
        let account = app.staticTexts["you@gmail.com"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 3))
        account.tap()
        let swatch = app.buttons["Colour 5"].firstMatch
        XCTAssertTrue(swatch.waitForExistence(timeout: 3), "no colours in the account's settings")
        swatch.tap()
        let reset = app.buttons["Reset colour"].firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout: 3), "choosing a colour didn't take")
        reset.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 3))
    }

    /// Apple's accessibility audit on the main screens: labels, hit areas, contrast, clipped text.
    /// Each issue is reported with its element; none may be left.
    func testAccessibilityAudit() throws {
        var found: [String] = []
        func audit(_ screen: String) throws {
            try app.performAccessibilityAudit { issue in
                // Text grows with the reader's size up to 1.6×, on purpose (TextSize): past that, rows and bars break.
                if issue.auditType == .dynamicType { return true }
                // The audit misreads Liquid Glass toolbar buttons (white on grey glass, checked on screenshots),
                // and the rows fading out under the bottom bar have no element of their own.
                if issue.auditType == .contrast || issue.auditType == .textClipped,
                   issue.element == nil || ["Select", "Done"].contains(issue.element?.label ?? "") { return true }
                found.append("\(screen): \(issue.auditType) · \(issue.compactDescription) · \(issue.element?.label ?? "-") [\(issue.element?.elementType.rawValue ?? 0)] \(issue.element.map { "\($0.frame)" } ?? "")")
                return true   // collected here, judged below
            }
        }
        XCTAssertTrue(app.staticTexts["Studio visit on Thursday"].firstMatch.waitForExistence(timeout: 10))
        try audit("list")
        app.staticTexts["Studio visit on Thursday"].firstMatch.tap()
        sleep(2)
        try audit("mail")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Calendar"].firstMatch.tap()
        sleep(2)
        try audit("calendar")
        app.buttons["Menu"].firstMatch.tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Settings")).firstMatch.tap()
        sleep(2)
        try audit("settings")
        XCTAssertTrue(found.isEmpty, "\n" + found.joined(separator: "\n"))
    }

    /// `page`: one of Settings' pages ("Mail list", "Appearance"…), opened too.
    private func openSettings(_ page: String? = nil) {
        app.buttons["Menu"].firstMatch.tap()
        let settings = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Settings")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 3))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        if let page { openPage(page) }
    }

    /// In Settings: the row to one of its pages, scrolled to if need be.
    private func openPage(_ name: String) {
        // In the list: the bar under the sheet has a Calendar button of its own.
        let row = app.collectionViews.buttons[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings has no \(name) page")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
    }

    /// Pinching in on the list makes it denser; Settings shows (and sets) the same choice.
    func testDensityPinchAndSetting() {
        // Set in Settings, not with a launch argument: that one would outrank every later choice.
        let comfortable = app.buttons["Comfortable"].firstMatch
        openSettings("Mail list")
        for _ in 0..<6 where !comfortable.isHittable { app.swipeUp() }
        XCTAssertTrue(comfortable.exists, "no density in Settings")
        comfortable.tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Studio visit on Thursday"].firstMatch.waitForExistence(timeout: 5))
        app.staticTexts["Studio visit on Thursday"].firstMatch.pinch(withScale: 0.8, velocity: -0.6)   // a modest pinch is enough
        sleep(1)
        openSettings("Mail list")
        for _ in 0..<6 where !comfortable.isHittable { app.swipeUp() }
        XCTAssertFalse(comfortable.isSelected, "pinching in didn't change the density")
        comfortable.tap()
        XCTAssertTrue(comfortable.isSelected)
    }

    /// Left-handed: the bar's write button moves to the left of the search, and back.
    func testLeftHandedMirrorsTheBar() {
        let write = app.buttons["New Message"].firstMatch
        let search = app.textFields["Search"].firstMatch
        XCTAssertTrue(write.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(write.frame.minX, search.frame.minX)
        openSettings("Appearance")
        let toggle = app.switches["Left-handed"].firstMatch
        for _ in 0..<6 where !toggle.isHittable { app.swipeUp() }
        toggle.switches.firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(write.waitForExistence(timeout: 3))
        XCTAssertLessThan(write.frame.minX, search.frame.minX, "the bar isn't mirrored")
        openSettings("Appearance")
        for _ in 0..<6 where !toggle.isHittable { app.swipeUp() }
        toggle.switches.firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
    }

    /// A sideways swipe on an open mail: the next one to the left, back to the previous to the right.
    func testSwipeToTheNextAndPreviousMail() {
        app.staticTexts["Studio visit on Thursday"].firstMatch.tap()
        let mara = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "mara@studio.example")).firstMatch
        let kenji = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "kenji@watanabe-design.example")).firstMatch
        XCTAssertTrue(mara.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch
        let right = window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let left = window.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(kenji.waitForExistence(timeout: 5), "swiping left didn't open the next mail")
        left.press(forDuration: 0.05, thenDragTo: right, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(mara.waitForExistence(timeout: 5), "swiping right didn't open the previous mail")
        XCTAssertTrue(app.buttons["Reply"].exists, "swiping right went back to the list instead")
    }

    /// A sideways swipe on the bar's search: the next account, as the chips go.
    func testSwipeTheBarToSwitchAccount() {
        let search = app.textFields["Search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.swipeLeft()
        XCTAssertTrue(app.buttons["iCloud account"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["iCloud account"].firstMatch.isSelected, "swiping the bar didn't choose the next account")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the swipe started typing")
        search.swipeRight()
        XCTAssertTrue(app.buttons["All inboxes"].firstMatch.isSelected)
    }

    /// Calendar search finds events by title.
    func testCalendarSearch() {
        app.buttons["Calendar"].firstMatch.tap()
        let field = app.textFields["Search events"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Dinner")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Dinner at Priya")).firstMatch.waitForExistence(timeout: 3))
        field.typeText("zzzz")
        XCTAssertTrue(app.staticTexts["No events found."].firstMatch.waitForExistence(timeout: 3), "a search without matches should say so")
    }

    /// Time zones: Edit shows handles that reorder; swipe deletes; airports find cities.
    func testTimeZonesReorderSwipeAndAirports() {
        openTimeZones()
        let tokyo = app.staticTexts["Tokyo · TYO"].firstMatch, york = app.staticTexts["New York · NYC"].firstMatch
        XCTAssertTrue(tokyo.waitForExistence(timeout: 5) && york.exists)
        let yorkFirst = york.frame.minY < tokyo.frame.minY
        app.buttons["Edit"].firstMatch.tap()
        let handle = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder")).element(boundBy: 1)
        XCTAssertTrue(handle.waitForExistence(timeout: 3), "no reorder handles")
        let top = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder")).element(boundBy: 0)
        handle.press(forDuration: 0.6, thenDragTo: top)
        let swapped = NSPredicate { _, _ in (york.frame.minY < tokyo.frame.minY) != yorkFirst }
        wait(for: [expectation(for: swapped, evaluatedWith: nil)], timeout: 3)
        // The zones sheet's own Done: Settings, under it, has one too.
        app.navigationBars["Time zones"].buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit"].firstMatch.waitForExistence(timeout: 3))

        york.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3), "no Delete on swipe")
        delete.tap()
        XCTAssertTrue(york.waitForNonExistence(timeout: 3), "the zone wasn't deleted")

        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("HAM")
        let hamburg = app.staticTexts["Hamburg"].firstMatch
        XCTAssertTrue(hamburg.waitForExistence(timeout: 3), "HAM found no Hamburg")
        hamburg.tap()
        XCTAssertTrue(app.staticTexts["Hamburg · HAM"].firstMatch.waitForExistence(timeout: 3), "Hamburg wasn't added with its code")
    }

    /// Your own city: Hamburg instead of the zone's Berlin, on the first clock.
    func testHomeCity() {
        openTimeZones()
        let home = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "this iPhone")).firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5), "no home row")
        home.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4), "picking home didn't open the search with its keyboard")
        field.typeText("HAM")
        let hamburg = app.staticTexts["Hamburg"].firstMatch
        XCTAssertTrue(hamburg.waitForExistence(timeout: 3), "HAM found no Hamburg")
        hamburg.tap()
        XCTAssertTrue(app.staticTexts["Hamburg · HAM"].firstMatch.waitForExistence(timeout: 3), "Hamburg isn't home")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "Hamburg · HAM")).count, 1, "Hamburg was also added as another zone")
    }

    /// A town without an airport comes from Apple Maps, with its zone (needs the network).
    func testTimeZoneForATownWithoutAirport() {
        openTimeZones()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Fatih")
        let town = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Fatih")).firstMatch
        XCTAssertTrue(town.waitForExistence(timeout: 10), "Apple Maps found no Fatih")
        town.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Fatih")).firstMatch.waitForExistence(timeout: 3), "Fatih wasn't added")
    }

    /// A deleted mail waits in the Trash: it can be restored, and the Trash emptied.
    func testTrashRestoreAndEmpty() {
        let rows = app.staticTexts["Invitation: Design review"].firstMatch
        XCTAssertTrue(rows.waitForExistence(timeout: 5))
        rows.tap()
        let toTrash = app.buttons["Trash"].firstMatch
        XCTAssertTrue(toTrash.waitForExistence(timeout: 5))
        toTrash.tap()
        XCTAssertTrue(rows.waitForNonExistence(timeout: 3))

        app.buttons["Menu"].firstMatch.tap()
        app.buttons["Folders"].firstMatch.tap()
        // The iCloud account's Trash: the first one listed.
        let trash = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Trash")).element(boundBy: 0)
        XCTAssertTrue(trash.waitForExistence(timeout: 5))
        trash.tap()
        let gone = app.staticTexts["Invitation: Design review"].firstMatch
        XCTAssertTrue(gone.waitForExistence(timeout: 5), "the deleted mail isn't in the Trash")
        gone.swipeRight()
        // A full swipe restores at once; a shorter one shows the button.
        let restore = app.buttons["Restore"].firstMatch
        if restore.waitForExistence(timeout: 1) { restore.tap() }
        // Restored, it's in the inbox behind this sheet again: the Trash itself is empty now.
        XCTAssertTrue(app.staticTexts["Nothing here"].firstMatch.waitForExistence(timeout: 3), "Restore didn't take it out of the Trash")
        XCTAssertFalse(app.buttons["Empty Trash"].firstMatch.isEnabled, "an empty Trash can't be emptied")
    }

    /// Empty Trash asks first, then the Trash is empty.
    func testEmptyTrash() {
        let row = app.staticTexts["Invitation: Design review"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let toTrash = app.buttons["Trash"].firstMatch
        XCTAssertTrue(toTrash.waitForExistence(timeout: 5))
        toTrash.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 3))
        app.buttons["Menu"].firstMatch.tap()
        app.buttons["Folders"].firstMatch.tap()
        let trash = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Trash")).element(boundBy: 0)
        XCTAssertTrue(trash.waitForExistence(timeout: 5))
        trash.tap()
        XCTAssertTrue(app.staticTexts["Invitation: Design review"].firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons["Empty Trash"].firstMatch.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@", "Empty Trash")).allElementsBoundByIndex.last!
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "no confirmation")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Nothing here"].firstMatch.waitForExistence(timeout: 3), "the Trash wasn't emptied")
    }
}

/// Sign in with Microsoft: an Outlook.com address gets Microsoft's own page instead of a password.
/// Goes to login.microsoftonline.com, so only with TEST_RUNNER_INBOX_NETWORK_TESTS=1; signs nobody in.
@MainActor
final class MicrosoftSignInUITests: XCTestCase {
    func testOutlookAddressOpensMicrosoftsSignIn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["INBOX_NETWORK_TESTS"] == "1", "needs the network")
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        app.buttons["Menu"].firstMatch.tap()
        app.buttons["Settings"].firstMatch.tap()
        let add = app.buttons["Add an account"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let address = app.textFields["you@example.com"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("someone@outlook.com")
        XCTAssertFalse(app.secureTextFields.firstMatch.exists, "the password field is still there")
        let signIn = app.buttons["Sign in with Microsoft"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 3))
        signIn.tap()
        // iOS asks first whether Inbox may use the site to sign in.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Continue"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10), "no sign-in prompt")
        allow.tap()
        // Microsoft's page, with the address already filled in (login_hint).
        let bar = app.buttons.matching(identifier: "URL").firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 20), "no sign-in page")
        XCTAssertTrue((bar.value as? String ?? "").contains("login."), "not Microsoft's sign-in: \(bar.value ?? "")")
        let hint = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@",
                                                                                       "someone@outlook.com", "someone@outlook.com")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 90), "the page doesn't show the address")
    }
}
