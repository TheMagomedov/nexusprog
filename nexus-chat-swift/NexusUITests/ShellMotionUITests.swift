import XCTest

@MainActor
final class ShellMotionUITests: XCTestCase {
    func testTabRoundTripPreservesSettingsReadingPosition() {
        let app = launchPreview(screen: "settings")
        let scroll = element("settings-scroll", in: app)
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Конфиденциальность")).firstMatch
        for _ in 0..<6 {
            if row.exists, row.isHittable, row.frame.minY > 180, row.frame.maxY < app.frame.height - 180 { break }
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.72))
                .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.42)))
        }
        XCTAssertTrue(row.isHittable)
        let before = row.frame.minY
        for title in ["Звонки", "Чаты", "Лента", "Настройки"] {
            let tab = app.tabBars.buttons[title]
            waitForHittable(tab)
            tab.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        }
        waitForHittable(row)
        XCTAssertEqual(row.frame.minY, before, accuracy: 8, "Tab transitions must preserve the Settings reading offset")
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Settings bottom edge after four-tab round trip"
        image.lifetime = .keepAlways
        add(image)
    }

    func testStoryViewerClosePreservesTheExpandedRailAndInboxOffset() {
        let app = launchPreview(screen: "chats")
        let toggle = app.buttons["chat-list-stories-toggle"]
        waitForHittable(toggle)
        if toggle.value as? String != "Раскрыто" { toggle.tap() }
        let peer = app.buttons["story-rail-preview-dog"]
        waitForHittable(peer)
        // The injected SwiftUI scroll wrapper is flattened into the host's
        // accessible chrome. Its actual story controls are stable AX elements.
        let neighbouringPeers = ["story-rail-preview-16bit-team", "story-rail-preview-pepe"]
            .map { app.buttons[$0] }
        for neighbour in neighbouringPeers { waitForHittable(neighbour) }
        let inboxRow = app.buttons["chat-row-preview-alexandra"]
        XCTAssertTrue(inboxRow.waitForExistence(timeout: 5))
        let peerX = peer.frame.minX
        let inboxY = inboxRow.frame.minY

        peer.tap()
        let close = app.buttons["story-viewer-close"]
        waitForHittable(close)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        waitForHittable(peer)
        for neighbour in neighbouringPeers {
            XCTAssertTrue(neighbour.exists && neighbour.isHittable,
                          "Closing the viewer must preserve the other visible story controls")
        }
        XCTAssertEqual(toggle.value as? String, "Раскрыто")
        XCTAssertEqual(peer.frame.minX, peerX, accuracy: 8, "Closing a story must retain the horizontal rail position")
        XCTAssertEqual(inboxRow.frame.minY, inboxY, accuracy: 8, "Closing a story must not move the inbox")
    }

    private func launchPreview(screen: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-light",
                               "--nexus-ui-preview-\(screen)", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Разрешить", "Allow"] {
            if springboard.buttons[label].waitForExistence(timeout: 1) {
                springboard.buttons[label].tap()
                break
            }
        }
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func waitForHittable(_ element: XCUIElement) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
    }
}
