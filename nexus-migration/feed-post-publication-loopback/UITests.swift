import XCTest

@MainActor final class FeedPostComposerUITests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.nexus.qa.personalpost")
    let bodyText = "One server post"
    let questionText = "How does it work?"
    let subsequent = "A separate draft"
    enum Failure: Error { case expected(String) }
    func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    func wait(_ message: String, _ predicate: @escaping () -> Bool) throws {
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in predicate() }, object: nil)], timeout: 18) != .completed {
            evidence("failure-" + message)
            throw Failure.expected(message)
        }
    }
    func evidence(_ label: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = label + "-screen"; screenshot.lifetime = .keepAlways; add(screenshot)
        let ax = XCTAttachment(string: app.debugDescription)
        ax.name = label + "-ax"; ax.lifetime = .keepAlways; add(ax)
    }
    func tap(_ id: String) throws {
        let control = element(id)
        try wait("tap-" + id) { control.exists && control.isHittable && control.isEnabled }
        control.tap()
    }
    func compose() throws {
        try tap("feed-compose")
        try wait("server-editor") { self.element("feed-compose-body").exists }
        let options = app.segmentedControls["feed-compose-kind"].buttons
        XCTAssertEqual(options.count, 2)
        XCTAssertTrue(options["Note"].exists && options["Question"].exists)
    }
    func launch() {
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
    }
    func type(_ id: String, _ value: String) throws {
        let field = element(id)
        try tap(id)
        field.typeText(value)
        try wait("original-text") { field.value as? String == value }
    }
    func known(question: Bool) throws {
        continueAfterFailure = false
        defer { app.terminate() }
        launch(); try compose()
        if question {
            app.segmentedControls["feed-compose-kind"].buttons["Question"].tap()
            try type("feed-compose-title", questionText)
        } else { try type("feed-compose-body", bodyText) }
        evidence("entered-post")
        try tap("feed-compose-publish")
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'feed-post-open-'")).firstMatch
        try wait("server-post") { card.exists && self.element("feed-compose").exists }
        let id = String(card.identifier.dropFirst("feed-post-open-".count))
        XCTAssertNotNil(UUID(uuidString: id))
        evidence("exact-allocated-" + id)
        try compose(); try type("feed-compose-body", subsequent)
        try tap("feed-compose-close")
        try wait("closed") { self.element("feed-compose").isHittable }
        app.terminate()
        launch(); try compose()
        try wait("new-draft-after-restart") { self.element("feed-compose-body").value as? String == self.subsequent }
        evidence("reopened-new-draft")
    }
    func testOfflineEditorPersistsAcrossColdRelaunch() throws {
        continueAfterFailure = false
        defer { app.terminate() }
        launch(); try compose()
        try wait("offline-availability") { self.element("feed-compose-unavailable").exists }
        try type("feed-compose-body", "Draft saved entirely offline")
        XCTAssertFalse(app.buttons["feed-compose-publish"].isEnabled)
        try tap("feed-compose-close")
        try wait("offline-close") { self.element("feed-compose").isHittable }
        app.terminate()
        launch(); try compose()
        try wait("offline-reopen") { self.element("feed-compose-body").value as? String == "Draft saved entirely offline" }
        XCTAssertFalse(app.buttons["feed-compose-publish"].isEnabled)
        XCTAssertTrue(element("feed-compose-unavailable").exists)
        evidence("offline-draft-after-cold-relaunch")
    }
    func testText() throws { try known(question: false) }
    func testQuestion() throws { try known(question: true) }
    func testLost() throws {
        continueAfterFailure = false
        defer { app.terminate() }
        launch(); try compose()
        try type("feed-compose-body", bodyText)
        try tap("feed-compose-publish")
        try wait("stopped-after-apply") { self.app.state == .notRunning }
        launch(); try compose()
        let status = element("feed-compose-publication-status")
        try wait("accepted-without-locator") { status.exists }
        XCTAssertTrue(status.label.contains("identifier is still unavailable"))
        XCTAssertEqual(element("feed-compose-body").value as? String,bodyText)
        evidence("accepted-unlocated-after-process-relaunch")
        let publish = app.buttons["feed-compose-publish"]
        XCTAssertTrue(publish.exists)
        XCTAssertFalse(publish.isEnabled)
    }
}
