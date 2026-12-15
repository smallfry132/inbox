import XCTest

/// Short scenes played slowly while the Simulator records, for the website's clips (made-up mail).
/// Skipped unless FILM=1 (xcodebuild: TEST_RUNNER_FILM=1).
@MainActor
final class FilmUITests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FILM"] == "1", "only when filming")
        continueAfterFailure = true
        app.launchArguments = ["-demo"]
        app.launch()
        _ = app.staticTexts["Studio visit on Thursday"].firstMatch.waitForExistence(timeout: 10)
        sleep(2)
    }

    /// Open the sign-in code mail, copy the code, back.
    func testFilmCode() {
        app.staticTexts["Your GitHub sign-in code"].firstMatch.tap()
        sleep(2)
        let copy = app.buttons["Copy code"].firstMatch
        if copy.waitForExistence(timeout: 3) { copy.tap() }
        sleep(2)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(2)
    }

    /// Hold a mail: the preview and what to do with it.
    func testFilmPeek() {
        app.staticTexts["Studio visit on Thursday"].firstMatch.press(forDuration: 0.9)
        sleep(3)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        sleep(1)
    }

    /// The week unfolds into the month under a slow finger, and folds back.
    func testFilmUnfold() {
        app.buttons["Calendar"].firstMatch.tap()
        sleep(2)
        let strip = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2026")).firstMatch
        let start = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 220)), withVelocity: 120, thenHoldForDuration: 0.3)
        sleep(2)
        let again = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2026")).element(boundBy: 10)
        let from = again.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -220)), withVelocity: 120, thenHoldForDuration: 0.3)
        sleep(2)
        // And by pinching, slowly.
        app.scrollViews.firstMatch.pinch(withScale: 1.8, velocity: 0.4)
        sleep(2)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "2026")).element(boundBy: 10).pinch(withScale: 0.5, velocity: -0.4)
        sleep(2)
    }

    /// Read a mail, pull past its end, and the next one comes up.
    func testFilmNext() {
        app.staticTexts["Studio visit on Thursday"].firstMatch.tap()
        sleep(2)
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
                   withVelocity: .slow, thenHoldForDuration: 0.8)
        sleep(3)
    }
}
