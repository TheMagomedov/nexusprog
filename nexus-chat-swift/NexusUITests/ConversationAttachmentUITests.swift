import XCTest

@MainActor
final class ConversationAttachmentUITests: XCTestCase {
    func testSelectedPhotoCanBeInspectedAndRemovedWithoutLosingCaption() {
        verifyInspection(document: false)
    }

    func testSelectedDocumentCanBeInspectedAndRemovedWithoutLosingCaption() {
        verifyInspection(document: true)
    }

    /// Also run with accessibility text sizing; all actions must remain
    /// reachable by scrolling instead of clipping inside a fixed-height grid.
    func testAttachmentPickerActionsRemainReachable() {
        continueAfterFailure = false
        let app = application(selected: false)
        app.launch()
        dismissNotificationPermission()
        let attach = app.buttons["composer-attachment-button"]
        XCTAssertTrue(attach.waitForExistence(timeout: 10))
        attach.tap()
        let close = app.buttons["attachment-picker-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        for identifier in [
            "attachment-picker-photos", "attachment-picker-document",
            "attachment-picker-voice", "attachment-picker-video-note",
        ] {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            for _ in 0..<3 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable, "Picker action is unreachable: \(identifier)")
            assertTouchArea(button)
        }
        XCTAssertTrue(close.isHittable, "Close remains fixed above the scrollable action list")
        close.tap()
        XCTAssertTrue(attach.waitForExistence(timeout: 5))
    }

    private func verifyInspection(document: Bool) {
        continueAfterFailure = false
        let app = application(selected: true, document: document)
        app.launch()
        dismissNotificationPermission()
        let preview = app.buttons["pending-attachment-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        assertTouchArea(preview)
        let field = identified("message-composer-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Подпись к вложению")
        preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 4)).tap()
        let close = app.buttons["selected-attachment-preview-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        XCTAssertTrue(identified("selected-attachment-preview-content", in: app)
            .waitForExistence(timeout: 8), "The selected local file must open in the system viewer")
        XCTAssertFalse(app.staticTexts["Предпросмотр недоступен"].exists)
        assertTouchArea(close)
        close.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 8), "Closing inspection retains the selected file")
        XCTAssertEqual(field.value as? String, "Подпись к вложению")
        let remove = app.buttons["pending-attachment-remove"]
        assertTouchArea(remove)
        remove.tap()
        XCTAssertTrue(waitUntil { !preview.exists })
        XCTAssertEqual(field.value as? String, "Подпись к вложению")
        XCTAssertTrue(app.buttons["composer-send-button"].isEnabled)
    }

    private func application(selected: Bool, document: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out",
            "--nexus-ui-preview-chat", "--nexus-ui-preview-light",
            "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
        ]
        if selected { app.launchArguments.append("--nexus-ui-preview-selected-attachment") }
        if document { app.launchArguments.append("--nexus-ui-preview-selected-attachment-document") }
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        return app
    }

    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func assertTouchArea(_ element: XCUIElement) {
        XCTAssertGreaterThanOrEqual(element.frame.width, 44)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44)
    }

    private func dismissNotificationPermission() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Разрешить", "Allow"] {
            if springboard.buttons[label].waitForExistence(timeout: 1) {
                springboard.buttons[label].tap()
                return
            }
        }
    }

    private func waitUntil(_ predicate: @escaping () -> Bool) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in predicate() }, object: nil
        )], timeout: 5) == .completed
    }
}
