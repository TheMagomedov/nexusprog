import XCTest

@MainActor
final class ConversationDesignUITests: XCTestCase {
    func testForwardSearchAndCancelInLightAppearance() { verifyForwardPicker(light: true) }
    func testForwardSearchAndCancelInDarkAppearance() { verifyForwardPicker(light: false) }

    func testForwardTargetsRemainReachableWithAccessibilityText() {
        verifyForwardPicker(light: true, accessibilityText: true)
    }

    func testUnreadSeparatorKeepsCountOnOneLine() {
        let app = launch(light: true, extra: ["--nexus-ui-preview-long-chat"])
        let separator = identified("conversation-unread-separator", in: app)
        XCTAssertTrue(separator.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(separator.frame.height, 55, "Unread label must not wrap into a second line")
        XCTAssertGreaterThan(separator.frame.width, 180)
        attach(app, "Unread marker and soft conversation edges")
    }

    func testStandaloneWebLinkUsesReadableCardWithoutDuplicatingTheURL() {
        let app = launch(light: true, extra: ["--nexus-local-lab"])
        let field = identified("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("https://example.com/notes/Useful%20page?ref=nexus")
        let send = app.buttons["composer-send-button"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertTrue(send.isEnabled)
        send.tap()
        let card = identified("message-link-preview", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(card.isHittable)
        XCTAssertTrue(card.label.contains("example.com"))
        XCTAssertTrue(card.label.contains("Useful page"))
        XCTAssertFalse(card.label.contains("ref=nexus"))
        XCTAssertGreaterThanOrEqual(card.frame.height, 44)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(card.frame))
        attach(app, "Local link card with domain and readable path")
    }

    private func verifyForwardPicker(light: Bool, accessibilityText: Bool = false) {
        let app = launch(light: light, accessibilityText: accessibilityText)
        let message = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Привет! Нативная версия Nexus"
        )).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        let attachment = app.buttons["composer-attachment-button"]
        XCTAssertTrue(attachment.isHittable)
        XCTAssertGreaterThanOrEqual(attachment.frame.width, 44)
        XCTAssertGreaterThanOrEqual(attachment.frame.height, 44)
        attach(app, "Chat material edges — \(light ? "light" : "dark") — large text \(accessibilityText)")
        message.press(forDuration: 0.6)
        let forward = app.buttons["Переслать"]
        XCTAssertTrue(forward.waitForExistence(timeout: 5))
        forward.tap()
        let search = app.textFields["forward-chat-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let cancel = app.buttons["forward-message-cancel"]
        if !cancel.waitForExistence(timeout: 5) {
            attach(app, "Forward cancel missing")
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
        XCTAssertTrue(cancel.isHittable)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
        let target = app.buttons["forward-target-preview-nexus-team"]
        let scroll = identified("forward-targets-scroll", in: app)
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        // Lazy recipient rows are created as they enter the scroll viewport.
        // Large text must remain reachable by normal scrolling as well.
        for _ in 0..<5 where !target.exists || !target.isHittable { scroll.swipeUp() }
        XCTAssertTrue(target.exists)
        XCTAssertTrue(target.isHittable)
        XCTAssertGreaterThanOrEqual(target.frame.height, 44)
        XCTAssertLessThanOrEqual(target.frame.maxX, app.windows.firstMatch.frame.maxX - 12)
        attach(app, "Forward picker — \(light ? "light" : "dark") — large text \(accessibilityText)")
        search.tap()
        search.typeText("Nexus")
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["forward-target-preview-saved"].waitForNonExistence(timeout: 5))
        let clear = app.buttons["forward-chat-search-clear"]
        XCTAssertTrue(clear.isHittable)
        XCTAssertGreaterThanOrEqual(clear.frame.width, 44)
        XCTAssertGreaterThanOrEqual(clear.frame.height, 44)
        clear.tap()
        XCTAssertTrue(app.buttons["forward-target-preview-saved"].waitForExistence(timeout: 5))
        XCTAssertTrue(cancel.isHittable, "Cancel must remain above the keyboard")
        cancel.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
        XCTAssertTrue(identified("message-composer-field", in: app).waitForExistence(timeout: 5))
    }

    private func launch(light: Bool, accessibilityText: Bool = false, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-chat",
            "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
        ] + extra
        if light { app.launchArguments.append("--nexus-ui-preview-light") }
        if accessibilityText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Разрешить", "Allow"] where springboard.buttons[label].waitForExistence(timeout: 1) {
            springboard.buttons[label].tap()
            break
        }
        return app
    }

    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
