import XCTest

@MainActor
final class ContactReportUITests: XCTestCase {
    func testLightReportKeepsSubmitAndCancelAboveKeyboard() {
        verifyEditing(prefersLight: true)
    }

    func testDarkReportEnforcesReasonLimitAndPreservesDraft() {
        verifyEditing(prefersLight: false, checksLimit: true)
    }

    func testAccessibilityReportKeepsControlsReachable() {
        verifyEditing(prefersLight: false, accessibilityText: true)
    }

    private func verifyEditing(
        prefersLight: Bool,
        accessibilityText: Bool = false,
        checksLimit: Bool = false
    ) {
        continueAfterFailure = false
        let app = launchReport(prefersLight: prefersLight, accessibilityText: accessibilityText)
        let editor = app.textViews["contact-report-reason-field"]
        let submit = app.buttons["contact-report-submit"]
        let cancel = app.buttons["contact-report-cancel"]
        let counter = app.staticTexts["contact-report-counter"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertFalse(submit.isEnabled, "An empty report cannot be submitted")
        assertVisibleControl(submit, in: app)
        assertVisibleControl(cancel, in: app)
        XCTAssertGreaterThanOrEqual(editor.frame.minX - app.frame.minX, 15)
        XCTAssertGreaterThanOrEqual(app.frame.maxX - editor.frame.maxX, 15)
        attachScreenshot(app, name: "Nexus report at rest")

        // On accessibility sizes the header may initially push the editor
        // below the scroll viewport. Reveal its real visible area first.
        let scroll = app.descendants(matching: .any)
            .matching(identifier: "contact-report-scroll").firstMatch
        var visibleEditor = editor.frame.intersection(scroll.frame)
            .intersection(CGRect(x: app.frame.minX, y: cancel.frame.maxY,
                                 width: app.frame.width,
                                 height: max(0, submit.frame.minY - cancel.frame.maxY)))
        for _ in 0..<3 where visibleEditor.height < 44 {
            scroll.swipeUp()
            visibleEditor = editor.frame.intersection(scroll.frame)
                .intersection(CGRect(x: app.frame.minX, y: cancel.frame.maxY,
                                     width: app.frame.width,
                                     height: max(0, submit.frame.minY - cancel.frame.maxY)))
        }
        XCTAssertGreaterThanOrEqual(visibleEditor.height, 44, "The editor must be reachable by scrolling")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: visibleEditor.midX - app.frame.minX,
            dy: visibleEditor.midY - app.frame.minY
        )).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5),
                      "This regression requires the software keyboard to actually be visible")

        let input = checksLimit ? String(repeating: "а", count: 1005) : "Навязчивые сообщения"
        editor.typeText(input)
        let expected = String(input.prefix(1000))
        let draftMatches = waitUntil { (editor.value as? String) == expected }
        let actual = editor.value as? String
        if !draftMatches {
            attachScreenshot(app, name: "Report draft length failure")
            let diagnostic = XCTAttachment(string: """
                Expected count: \(expected.count)
                Actual count: \(actual?.count ?? -1)
                Counter: \(counter.label)
                Actual value: \(String(reflecting: actual))

                \(app.debugDescription)
                """)
            diagnostic.name = "Report draft value and accessibility hierarchy"
            diagnostic.lifetime = .keepAlways
            add(diagnostic)
        }
        XCTAssertTrue(draftMatches,
                      "The complete draft is retained and its character limit is enforced; "
                        + "expected count=\(expected.count), actual count=\(actual?.count ?? -1), "
                        + "actual prefix=\(String(reflecting: actual.map { String($0.prefix(40)) })), "
                        + "actual suffix=\(String(reflecting: actual.map { String($0.suffix(40)) }))")
        XCTAssertTrue(submit.isEnabled)
        // SwiftUI localizes interpolated numbers (Russian groups 1000 as
        // "1 000"). Verify the same count without assuming a separator.
        XCTAssertTrue(counter.label.filter { !$0.isWhitespace }
            .contains("\(expected.count)из1000"), counter.label)
        XCTAssertTrue(waitUntil {
            submit.frame.maxY <= app.keyboards.firstMatch.frame.minY + 1
                && submit.isHittable && cancel.isHittable
        }, "Submitting and cancelling must stay reachable above the keyboard")
        assertVisibleControl(submit, in: app)
        assertVisibleControl(cancel, in: app)
        attachScreenshot(app, name: "Nexus report with keyboard")

        let done = app.buttons["contact-report-keyboard-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, expected, "Dismissing the keyboard must not clear the report")
        assertVisibleControl(submit, in: app)
        cancel.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
    }

    private func launchReport(prefersLight: Bool, accessibilityText: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out",
            "--nexus-ui-preview-contact-profile",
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
        let more = app.buttons["Ещё"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let report = app.buttons["Пожаловаться"]
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        report.tap()
        return app
    }

    private func assertVisibleControl(_ control: XCUIElement, in app: XCUIApplication) {
        let ready = waitUntil {
            control.exists && control.isHittable
                && control.frame.width >= 44 && control.frame.height >= 44
                && app.frame.insetBy(dx: -1, dy: -1).contains(control.frame)
        }
        if !ready {
            attachScreenshot(app, name: "Report control geometry failure")
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Report accessibility hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
        XCTAssertTrue(ready, "\(control.identifier) must have a visible 44pt target: \(control.frame)")
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitUntil(_ predicate: @escaping () -> Bool) -> Bool {
        if predicate() { return true }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in predicate() }, object: nil
        )], timeout: 5) == .completed
    }
}
