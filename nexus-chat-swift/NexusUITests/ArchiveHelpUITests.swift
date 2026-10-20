import XCTest

@MainActor
final class ArchiveHelpUITests: XCTestCase {
    func testArchiveHelpClosesAndReopensWithoutChangingTheChat() {
        verifyHelp(english: false, accessibilityText: false)
    }

    func testArchiveHelpRemainsReadableInEnglishDarkAppearanceAndLargestText() {
        verifyHelp(english: true, accessibilityText: true)
    }

    private func verifyHelp(english: Bool, accessibilityText: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-chats",
            "-AppleLanguages", english ? "(en)" : "(ru)", "-AppleLocale", english ? "en_US" : "ru_RU",
        ]
        if english { app.launchArguments.append("--nexus-ui-auth-language-en") }
        else { app.launchArguments.append("--nexus-ui-preview-light") }
        if accessibilityText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Разрешить", "Allow"] {
            if springboard.buttons[title].waitForExistence(timeout: 1) {
                springboard.buttons[title].tap()
                break
            }
        }

        let row = app.buttons["chat-row-preview-alexandra"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.isHittable)
        let originalState = row.value as? String
        for visit in 0..<2 {
            row.press(forDuration: 0.6)
            let about = app.buttons["chat-archive-help-open"]
            XCTAssertTrue(about.waitForExistence(timeout: 5))
            XCTAssertEqual(about.label, english ? "About the archive" : "Об архиве")
            about.tap()

            let help = identified("chat-archive-help", in: app)
            XCTAssertTrue(help.waitForExistence(timeout: 5))
            let title = identified("chat-archive-help-title", in: app)
            XCTAssertEqual(title.label, english ? "Chat archive" : "Архив чатов")
            let done = app.buttons["chat-archive-help-done"]
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            XCTAssertEqual(done.label, english ? "Got it" : "Понятно")
            XCTAssertTrue(done.isHittable)
            XCTAssertGreaterThanOrEqual(done.frame.height, 44)
            XCTAssertGreaterThanOrEqual(done.frame.width, 44)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(done.frame))

            let scroll = identified("chat-archive-help-scroll", in: app)
            for tipID in ["chat-archive-help-history", "chat-archive-help-restore", "chat-archive-help-notifications"] {
                let tip = identified(tipID, in: app)
                reveal(tip, in: scroll, above: done, window: app.windows.firstMatch)
                XCTAssertTrue(tip.exists)
                XCTAssertTrue(tip.isHittable, "Every explanation must remain reachable with larger text")
                XCTAssertGreaterThanOrEqual(tip.frame.minY, scroll.frame.minY - 1,
                                           "The explanation heading must remain inside the viewport")
                XCTAssertLessThanOrEqual(tip.frame.maxY, done.frame.minY + 1,
                                        "Pinned confirmation must not cover the explanation")
                XCTAssertGreaterThanOrEqual(tip.frame.minX, app.windows.firstMatch.frame.minX)
                XCTAssertLessThanOrEqual(tip.frame.maxX, app.windows.firstMatch.frame.maxX)
            }
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Archive help — \(english ? "English dark AX" : "Russian light") — visit \(visit + 1)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            done.tap()
            XCTAssertTrue(help.waitForNonExistence(timeout: 5))
            XCTAssertTrue(row.isHittable)
            XCTAssertEqual(row.value as? String, originalState,
                           "Reading archive help must not archive, mute or mark the chat as read")
        }
    }

    private func reveal(_ tip: XCUIElement, in scroll: XCUIElement,
                        above confirmation: XCUIElement, window: XCUIElement) {
        XCTAssertTrue(tip.exists)
        for _ in 0..<8 {
            let visible = scroll.frame.intersection(window.frame)
            let top = visible.minY + 8
            let bottom = min(visible.maxY, confirmation.frame.minY) - 8
            let height = bottom - top
            XCTAssertGreaterThan(height, 100, "Archive explanations need a usable scroll viewport")
            let frame = tip.frame
            XCTAssertLessThanOrEqual(frame.height, height,
                                    "One explanation must fit without hiding its heading or ending")
            if tip.isHittable, frame.minY >= top, frame.maxY <= bottom { return }

            // A fixed upward swipe can carry the whole AX-sized paragraph past the
            // viewport. Correct in either direction, by its measured overflow.
            let moveDown = frame.minY < top
            let overflow = moveDown ? top - frame.minY : max(0, frame.maxY - bottom)
            let distance = min(max(overflow + 16, 32), height * 0.5)
            let startY = moveDown ? top + 12 : bottom - 12
            let endY = startY + (moveDown ? distance : -distance)
            let origin = scroll.coordinate(withNormalizedOffset: .zero)
            let x = visible.midX - scroll.frame.minX
            let start = origin.withOffset(CGVector(dx: x, dy: startY - scroll.frame.minY))
            let end = origin.withOffset(CGVector(dx: x, dy: endY - scroll.frame.minY))
            start.press(forDuration: 0.05, thenDragTo: end,
                        withVelocity: .slow, thenHoldForDuration: 0.1)
        }
    }

    private func identified(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
}
