import XCTest

@MainActor final class FeedPagesUITests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.nexus.qa.feedpages.p27")
    var events: [[String: Any]] = []

    enum Failure: Error { case expected(String) }
    func wait(_ message: String, _ condition: @escaping () -> Bool) throws {
        let predicate = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        if XCTWaiter.wait(for: [predicate], timeout: 12) != .completed { throw Failure.expected(message) }
    }
    func key(_ n: Int) -> String { String(format: "20000000-0000-4000-8000-%012d", n) }
    func row(_ n: Int) -> XCUIElement { app.buttons["feed-post-open-" + key(n)].firstMatch }
    var more: XCUIElement { app.buttons["feed-posts-load-more"].firstMatch }

    func visible(_ n: Int) throws {
        try wait("server title and body \(n)") { self.row(n).exists && self.row(n).label.contains("Orbit entry \(n)")
            && self.row(n).label.contains("Server row \(n)") }
    }
    func tap(_ control: XCUIElement, _ event: String, label: String? = nil, down: Bool = false) throws {
        for _ in 0..<4 {
            if control.exists && control.isHittable { break }
            if down { app.swipeDown() } else { app.swipeUp() }
        }
        try wait(event) { control.exists && control.isHittable && control.isEnabled && (label == nil || control.label == label) }
        let frame = control.frame
        events.append(["tap": event, "time": Date().timeIntervalSince1970, "identifier": control.identifier,
                       "label": control.label, "frame": [frame.minX, frame.minY, frame.width, frame.height]])
        control.tap()
    }
    func evidence(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        let ax = XCTAttachment(string: app.debugDescription)
        ax.name = name + "-ax"
        ax.lifetime = .keepAlways
        add(ax)
    }

    func testSecondaryPagesThroughOrdinaryFeed() throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer {
            let history = XCTAttachment(data: (try? JSONSerialization.data(withJSONObject: events)) ?? Data(),
                                        uniformTypeIdentifier: "public.json")
            history.name = "user-taps"
            history.lifetime = .keepAlways
            add(history)
            app.terminate()
        }
        do {
            try visible(1)
            try tap(app.buttons["feed-post-author-" + key(1)], "author.open")
            try wait("author sheet") { self.app.buttons["feed-author-close"].exists && self.more.exists }
            try tap(more, "author.more", label: "More posts")
            try visible(2)
            evidence("author-second-page")
            try tap(more, "author.expire", label: "More posts")
            try wait("expired cursor needs a user reload") { self.more.exists && self.more.label == "Reload posts" }
            evidence("author-expired")
            try tap(more, "author.reload", label: "Reload posts")
            try wait("restored author continuation") { self.more.exists && self.more.label == "More posts" }
            try visible(2)
            try tap(app.buttons["feed-author-close"], "author.close")

            try tap(app.buttons["feed-tag-orbit"].firstMatch, "tag.open")
            try wait("tag more") { self.more.exists }
            try tap(more, "tag.more", label: "More posts")
            try visible(3)
            try wait("tag exhausted") { !self.more.exists }
            evidence("tag-second-page")
            try tap(app.navigationBars.buttons["Close"].firstMatch, "tag.close")

            let library = app.buttons["feed-library"].firstMatch
            try tap(library, "saved.open")
            try wait("saved more") { self.more.exists }
            try tap(more, "saved.more", label: "More posts")
            try visible(2)
            let saved = app.buttons["feed-save-" + key(2)].firstMatch
            try wait("confirmed selected bookmark") { saved.exists && saved.isSelected }
            try tap(saved, "saved.remove")
            try visible(3)
            try wait("removed entry no longer in saved window") { !self.row(2).exists }
            evidence("saved-refilled-to-two-pages")
            try tap(app.buttons["feed-library-close"], "saved.close")
            try tap(library, "saved.reopen")
            let tile = app.otherElements["feed-library-collection-60000000-0000-4000-8000-000000000001"].firstMatch
            let folder = tile.buttons["Orbit folder"]
            try wait("opened all saved before switching") { self.more.exists && folder.exists }
            try tap(folder, "folder.open")
            try visible(4)
            let content = app.otherElements["feed-library-content"].firstMatch
            try wait("folder replaced all saved rows") { !content.buttons["feed-post-open-" + self.key(1)].exists }
            try tap(more, "folder.more", label: "More posts")
            try visible(5)
            evidence("folder-second-page")
            try tap(more, "folder.deny", label: "More posts")
            try wait("revocation removed both loaded folder rows") {
                self.more.exists && self.more.label == "Retry loading posts" && !self.row(4).exists && !self.row(5).exists
            }
            evidence("folder-denied")
            try tap(app.buttons["feed-library-close"], "folder.close")
            try wait("revocation purged the originating timeline") { !self.row(1).exists && self.app.buttons["feed-library"].exists }
            evidence("timeline-after-denial")
        } catch { evidence("failure"); throw error }
    }
}
