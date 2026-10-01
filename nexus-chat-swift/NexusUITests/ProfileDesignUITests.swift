import XCTest

@MainActor
final class ProfileDesignUITests: XCTestCase {
    func testProfileEditorKeepsFieldLabelsAndCancelDiscardsChanges() {
        let app = launchProfile(prefersLight: true)
        openEditor(in: app)
        verifyFields(in: app)

        // Cancelling a draft must preserve the displayed account identity.
        // This does not submit a profile mutation or need a live backend.
        let username = app.textFields["profile-editor-username"]
        reveal(username, in: app)
        let original = username.value as? String
        XCTAssertNotNil(original)
        username.tap()
        username.typeText("_draft")
        XCTAssertNotEqual(username.value as? String, original)
        let cancel = app.buttons["profile-editor-cancel"]
        XCTAssertTrue(cancel.isHittable, "Cancel must remain reachable above the keyboard")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))

        openEditor(in: app)
        reveal(username, in: app)
        XCTAssertEqual(username.value as? String, original)
        attachScreenshot(app, name: "Profile light — cancelled draft restored")
    }

    func testProfileEditorFieldsAreReachableInDarkMode() {
        let app = launchProfile(prefersLight: false)
        openEditor(in: app)
        verifyFields(in: app)
        attachScreenshot(app, name: "Profile dark — labelled fields and readable email")
    }

    func testProfileEditorSupportsAccessibilityTextAndReachableActions() {
        let app = launchProfile(prefersLight: true, accessibilityText: true)
        openEditor(in: app)
        verifyFields(in: app)
        attachScreenshot(app, name: "Profile accessibility text — scrollable form")
        let cancel = app.buttons["profile-editor-cancel"]
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
    }

    private func verifyFields(in app: XCUIApplication) {
        for (identifier, label) in [
            ("profile-editor-name", "Имя"),
            ("profile-editor-bio", "О себе"),
            ("profile-editor-username", "Имя пользователя"),
            ("profile-editor-status", "Статус"),
        ] {
            let field = identified(identifier, in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 5), "Missing field: \(identifier)")
            reveal(field, in: app)
            XCTAssertEqual(field.label, label, "Filled fields must retain their accessible name")
            XCTAssertGreaterThanOrEqual(field.frame.height, 44)
            assertInsideWindow(field, in: app)
        }

        let email = identified("profile-editor-email", in: app)
        reveal(email, in: app)
        XCTAssertTrue(email.label.contains("Почта для входа"))
        XCTAssertTrue(email.label.contains("hello@nexus.local"))
        assertInsideWindow(email, in: app)
        for identifier in ["profile-editor-cancel", "profile-editor-done"] {
            let action = app.buttons[identifier]
            XCTAssertTrue(action.exists)
            XCTAssertTrue(action.isHittable)
            XCTAssertGreaterThanOrEqual(action.frame.width, 44)
            XCTAssertGreaterThanOrEqual(action.frame.height, 44)
            assertInsideWindow(action, in: app)
        }
    }

    private func launchProfile(
        prefersLight: Bool,
        accessibilityText: Bool = false
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out",
            "--nexus-ui-preview-settings",
            "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
        ]
        if prefersLight { app.launchArguments.append("--nexus-ui-preview-light") }
        if accessibilityText {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        }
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
        XCTAssertTrue(identified("settings-scroll", in: app).waitForExistence(timeout: 10))
        return app
    }

    private func openEditor(in app: XCUIApplication) {
        let heroEdit = app.buttons["settings-profile-edit"]
        let compactEdit = app.buttons["settings-compact-edit"]
        // The settings header has two presentations. An element from the
        // fading hero may still exist while the compact button is visible.
        // Wait for an actionable control instead of treating existence as
        // readiness; both controls open the same profile editor.
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                heroEdit.isHittable || compactEdit.isHittable
            },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        let edit = heroEdit.isHittable ? heroEdit : compactEdit
        XCTAssertTrue(edit.isHittable)
        XCTAssertGreaterThanOrEqual(edit.frame.width, 44)
        XCTAssertGreaterThanOrEqual(edit.frame.height, 44)
        edit.tap()
        XCTAssertTrue(app.buttons["profile-editor-cancel"].waitForExistence(timeout: 5))
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        let scroll = identified("profile-editor-scroll", in: app)
        XCTAssertTrue(scroll.exists)
        // Short drags stay inside this modal instead of swiping the whole app.
        // The form can be taller than the viewport at accessibility sizes.
        for _ in 0..<12 {
            let frame = element.frame
            let viewport = scroll.frame.intersection(app.windows.firstMatch.frame)
            if frame.minY >= viewport.minY + 8 && frame.maxY <= viewport.maxY - 8 { return }
            let moveUp = frame.maxY > viewport.maxY - 8
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: moveUp ? 0.72 : 0.28))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: moveUp ? 0.34 : 0.66))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTFail("Profile form field is clipped or unreachable: \(element.identifier)")
    }

    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func assertInsideWindow(_ element: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(element.frame.minX, window.minX)
        XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX)
        XCTAssertGreaterThanOrEqual(element.frame.minY, window.minY)
        XCTAssertLessThanOrEqual(element.frame.maxY, window.maxY)
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
