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
        let all = app.buttons["All inboxes"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 3))
        all.tap()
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
    func testHoldingAMailStartsChoosing() {
        let row = app.staticTexts["Studio visit on Thursday"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 0.8)
        XCTAssertTrue(app.navigationBars["1 selected"].waitForExistence(timeout: 3), "holding didn't start choosing")
        XCTAssertTrue(app.buttons["Archive"].exists && app.buttons["Delete"].exists)
        app.buttons["Done"].firstMatch.tap()
        row.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "mara@studio.example")).firstMatch.waitForExistence(timeout: 5))
    }

    /// Time zones are found by country too.
    func testTimeZoneByCountry() {
        app.buttons["Menu"].firstMatch.tap()
        let zones = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "zones")).firstMatch
        XCTAssertTrue(zones.waitForExistence(timeout: 3))
        zones.tap()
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
        let days = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2026"))
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 5))
        // Week or month as left last time (it's remembered): the title switches to the other.
        let week = days.count == 7
        XCTAssertTrue(week || days.count >= 28)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "December")).firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: week ? "count >= 28" : "count == 7"), evaluatedWith: days)], timeout: 3)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Inbox")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Select"].firstMatch.waitForExistence(timeout: 3), "the switch didn't go back to Mail")
    }

    /// Calendar search finds events by title.
    func testCalendarSearch() {
        app.buttons["Calendar"].firstMatch.tap()
        let field = app.textFields["Search events"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Dinner")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Dinner at Priya")).firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Standup"].exists, "search should leave only matching events")
    }
}
