import XCTest

@MainActor final class FeedPublicationUITests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.nexus.qa.commentpublication")
    let post = "20000000-0000-4000-8000-000000000001"
    let source = "30000000-0000-4000-8000-000000000001"
    let result = "30000000-0000-4000-8000-000000000033"
    let plain = "Reply from Feed"
    let next = "Second local draft"

    enum Failure: Error { case expected(String) }
    func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    func wait(_ message: String, _ predicate: @escaping () -> Bool) throws {
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in predicate() }, object: nil)], timeout: 15) != .completed {
            evidence("failure-" + message)
            throw Failure.expected(message)
        }
    }
    func tap(_ id: String) throws {
        let control = element(id)
        try wait("tap-" + id) { control.exists && control.isHittable && control.isEnabled }
        control.tap()
    }
    func evidence(_ label: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = label + "-screen"; screenshot.lifetime = .keepAlways; add(screenshot)
        let ax = XCTAttachment(string: app.debugDescription)
        ax.name = label + "-ax"; ax.lifetime = .keepAlways; add(ax)
    }
    func open() throws {
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        try tap("feed-comments-" + post)
        try wait("composer") { self.element("feed-comment-field").exists }
        XCTAssertFalse(element("feed-comment-attachments").exists)
        XCTAssertFalse(element("feed-comment-microphone").exists)
    }
    func write(_ text: String) throws {
        let field = element("feed-comment-field")
        try tap("feed-comment-field")
        field.typeText(text)
        try wait("typed-text") { (field.value as? String) == text }
    }
    func compose() throws {
        let bubble = element("feed-comment-" + source)
        try wait("reply-source") { bubble.isHittable }
        bubble.coordinate(withNormalizedOffset: .init(dx: 0.55, dy: 0.15)).press(forDuration: 0.9)
        try tap("feed-comment-reply-" + source)
        try wait("reply-preview") { self.element("feed-comment-reply-cancel").exists }
        try write(plain)
        let picker = element("feed-comment-expressions")
        XCTAssertTrue(picker.label == "Emoji" || picker.label == "Эмодзи")
        try tap("feed-comment-expressions")
        let close = element("feed-comment-expressions-close")
        XCTAssertTrue(close.label == "Close emoji picker" || close.label == "Закрыть выбор эмодзи")
        XCTAssertFalse(element("feed-comment-expression-mode").exists)
        try tap("feed-comment-emoji-0")
        try wait("emoji-in-body") { self.element("feed-comment-field").value as? String == self.plain + "😀" }
        evidence("text-reply-and-emoji")
    }
    func testVisibleReplyAndIndependentDraftAcrossRelaunch() throws {
        continueAfterFailure = false
        defer { app.terminate() }
        try open()
        try compose()
        try tap("feed-comment-send")
        try wait("canonical-comment") { self.element("feed-comment-" + self.result).exists }
        try wait("published") { self.element("feed-comment-published").exists }
        let status = element("feed-comment-published").label
        XCTAssertTrue(status == "Comment published." || status == "Комментарий опубликован.")
        evidence("server-allocated-visible-comment")
        try write(next)
        try tap("feed-detail-close")
        try wait("returned-to-feed") { self.element("feed-comments-" + self.post).isHittable }
        app.terminate()
        try open()
        try wait("restored-second-draft") { self.element("feed-comment-field").value as? String == self.next }
        XCTAssertTrue(element("feed-comment-" + result).exists)
        evidence("second-draft-after-relaunch")
    }
    func testLostReceiptShowsAcceptedWithoutIDAfterRelaunch() throws {
        continueAfterFailure = false
        defer { app.terminate() }
        try open()
        try compose()
        try tap("feed-comment-send")
        try wait("process-terminated-before-reply") { self.app.state == .notRunning }
        try open()
        let status = element("feed-comment-publication-status")
        try wait("accepted-without-id") { status.exists }
        XCTAssertTrue(status.label.contains("ID is not yet available") || status.label.contains("идентификатор пока недоступен"))
        XCTAssertEqual(element("feed-comment-field").value as? String, plain + "😀")
        XCTAssertFalse(element("feed-comment-send").isEnabled)
        evidence("accepted-unlocated-and-draft-after-relaunch")
    }
}
