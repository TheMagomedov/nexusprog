import XCTest

@MainActor final class FeedForwardUITests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.nexus.qa.feed-forward")
    let post = "20000000-0000-4000-8000-000000000001"
    let comment = "30000000-0000-4000-8000-000000000001"
    let chat = "60000000-0000-4000-8000-000000000001"

    func tap(_ element: XCUIElement) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 12), element.debugDescription)
        if !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
        XCTAssertTrue(element.isEnabled)
        element.tap()
    }

    func capture(_ name: String) {
        for attachment in [XCTAttachment(screenshot: app.screenshot()), XCTAttachment(string: app.debugDescription)] {
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func exercise(commentSource: Bool) throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        if commentSource {
            try tap(app.buttons["feed-comments-" + post])
            let text = app.staticTexts["комментарий-wire"].firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 15))
            text.press(forDuration: 1.0)
            try tap(app.buttons["feed-comment-share-" + comment].firstMatch)
        } else {
            try tap(app.buttons["feed-share-" + post])
        }
        let recipient = app.buttons["feed-forward-target-" + chat].firstMatch
        XCTAssertTrue(recipient.waitForExistence(timeout: 15))
        XCTAssertEqual(recipient.label, "Direct")
        XCTAssertFalse(app.buttons["feed-forward-review"].isEnabled)
        XCTAssertFalse(app.buttons["feed-forward-send"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["feed-forward-source"].firstMatch.exists)
        capture("source-and-recipients")
        try tap(recipient)
        try tap(app.buttons["feed-forward-review"])
        XCTAssertTrue(app.staticTexts["Direct"].firstMatch.exists)
        XCTAssertFalse(recipient.exists)
        capture("confirm-before-send")
        try tap(app.buttons["feed-forward-send"])
        let done = app.buttons["feed-forward-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Forwarded"].firstMatch.exists)
        capture("confirmed-delivery")
        try tap(done)
        XCTAssertTrue(app.buttons["feed-share-" + post].waitForExistence(timeout: 12))
    }

    func testAwaitingSendHistoryAfterRestart() throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        try tap(app.buttons["feed-share-" + post])
        try tap(app.buttons["feed-forward-target-" + chat])
        try tap(app.buttons["feed-forward-review"])
        try tap(app.buttons["feed-forward-send"])
        XCTAssertTrue(app.staticTexts["Awaiting send"].firstMatch.waitForExistence(timeout: 12))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["feed-share-" + post].waitForExistence(timeout: 12))
        try tap(app.buttons["feed-settings"])
        try tap(app.buttons["feed-menu-forwards"])
        XCTAssertTrue(app.staticTexts["Awaiting send"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["Awaiting confirmation"].exists)
        capture("unsent-in-history-after-restart")
        try tap(app.buttons["Cancel unsent forwards"])
        XCTAssertTrue(app.staticTexts["Cancelled before sending"].firstMatch.waitForExistence(timeout: 12))
        capture("cancelled-in-history")
        try tap(app.buttons["Done"])
        XCTAssertTrue(app.staticTexts["No new forwards."].waitForExistence(timeout: 12))
    }

    func testPost() throws { try exercise(commentSource: false) }
    func testComment() throws { try exercise(commentSource: true) }
}
