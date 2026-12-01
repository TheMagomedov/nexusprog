import XCTest

@MainActor final class HistoryPagesUITests: XCTestCase {
    func testScrollsThroughPersistedOfflineConversation() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.nexus.qa.historypages")
        app.launchEnvironment["NEXUS_HISTORY_QA_RUN"] = UUID().uuidString
        app.launchArguments = ["--seed", "-AppleLanguages", "(en)"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Fixture saved"].waitForExistence(timeout: 20))
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(en)"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["composer-attachment-button"].waitForExistence(timeout: 20))
        let oldest = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Offline row 000")).firstMatch
        let timeline = app.scrollViews.firstMatch
        XCTAssertTrue(timeline.exists)
        for index in 0..<32 {
            if oldest.exists && oldest.isHittable { break }
            let earlier = app.buttons.matching(NSPredicate(format: "label IN %@", ["Load earlier messages", "Загрузить предыдущие"])).firstMatch
            if earlier.exists && earlier.isHittable {
                earlier.tap()
            } else {
                // A tap on the system status bar returns the active scroll
                // view to the start; the native button also loads on appear.
                app.coordinate(withNormalizedOffset: .init(dx: 0.18, dy: 0.035)).tap()
                timeline.swipeDown(velocity: 2_500)
            }
            if [1, 8, 24].contains(index) {
                let tree = XCTAttachment(string: app.debugDescription)
                tree.name = "timeline-" + String(index)
                tree.lifetime = .keepAlways
                add(tree)
            }
        }
        XCTAssertTrue(oldest.exists && oldest.isHittable, "The oldest cached row must be visible after scrolling")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "oldest-offline-row"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
