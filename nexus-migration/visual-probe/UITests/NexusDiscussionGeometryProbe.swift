import XCTest

/// Independent observation of an already installed app. No app or Rust modules
/// are imported, linked, built, installed, or replaced by this test target.
@MainActor
final class NexusDiscussionGeometryProbe: XCTestCase {
    private let bundle = "com.nexuscorp.chat.telegram-preview"

    func testDiscussionCapsuleAndKeyboardInBothThemes() throws {
        // Geometry failures must not suppress the other theme's evidence.
        continueAfterFailure = true
        let app = XCUIApplication(bundleIdentifier: bundle)
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        addTeardownBlock { @MainActor in
            // Also restore light mode if a later navigation/input check throws.
            app.terminate()
            app.launch()
            try self.setAppearance(dark: false, in: app)
            app.terminate()
        }

        for dark in [true, false] {
            let theme = dark ? "dark" : "light"
            try setAppearance(dark: dark, in: app)
            for tab in ["Feed", "Chats", "Calls", "Settings"] {
                let button = app.buttons[tab]
                try require(button.waitForExistence(timeout: 10) && button.isHittable,
                            "Root tab \(tab) is available", in: app)
                button.tap()
                capture(app, "\(theme) — root \(tab)")
            }

            // Preserve a native conversation reference next to the discussion.
            app.buttons["Chats"].tap()
            let nativeChat = labelled("Анна · Демо", in: app)
            try require(nativeChat.waitForExistence(timeout: 10) && nativeChat.isHittable,
                        "Native fixture conversation is available", in: app)
            nativeChat.tap()
            try require(app.buttons["Send media"].waitForExistence(timeout: 10),
                        "Native conversation opened", in: app)
            capture(app, "\(theme) — native conversation reference")
            edgeBack(app)

            try openDiscussion(in: app)
            let field = editor(in: app)
            let capsule = identified("feed-comment-input-capsule", in: app)
            let composer = identified("feed-comment-composer", in: app)
            try require(field.waitForExistence(timeout: 10) && capsule.exists && composer.exists,
                        "Discussion exposes editor, capsule and composer separately", in: app)
            capture(app, "\(theme) — discussion before keyboard")
            recordGeometry(app, field: field, capsule: capsule, composer: composer,
                           title: "\(theme) — geometry before keyboard")
            XCTAssertGreaterThanOrEqual(capsule.frame.height, 44,
                                        "Measure the outer input capsule, independently of the inner text field")
            XCTAssertFalse(capsule.frame.isEmpty)
            XCTAssertTrue(capsule.frame.contains(field.frame),
                          "The visible text field belongs inside the measured capsule")

            let original = enteredText(field)
            let marker = "QAgeometry" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
            let origin = app.coordinate(withNormalizedOffset: .zero)
            // Hit the field's lower padding, away from Send/emoji/attachment
            // controls. This observes the actual hit behavior, not only AX size.
            let tap = CGPoint(x: field.frame.midX, y: capsule.frame.maxY - 3)
            XCTAssertTrue(capsule.frame.contains(tap))
            origin.withOffset(CGVector(dx: tap.x, dy: tap.y)).tap()
            let paddingOpenedKeyboard = app.keyboards.firstMatch.waitForExistence(timeout: 5)
            attach("tap=\(tap); lowerPaddingOpenedKeyboard=\(paddingOpenedKeyboard)",
                   title: "\(theme) — capsule lower-edge hit result")
            XCTAssertTrue(paddingOpenedKeyboard, "A tap near the capsule's lower edge opens the keyboard")
            if !paddingOpenedKeyboard {
                // Preserve the failure while still collecting the inner editor,
                // keyboard and second theme evidence.
                capture(app, "\(theme) — lower-edge tap failure")
                field.tap()
            }
            try require(app.keyboards.firstMatch.waitForExistence(timeout: 5),
                        "Discussion editor can open the keyboard", in: app)
            capture(app, "\(theme) — discussion with keyboard")
            recordGeometry(app, field: field, capsule: capsule, composer: composer,
                           title: "\(theme) — geometry with keyboard")
            XCTAssertGreaterThanOrEqual(capsule.frame.height, 44)
            XCTAssertLessThanOrEqual(composer.frame.maxY, app.keyboards.firstMatch.frame.minY + 2,
                                     "The input panel remains above the keyboard")

            // No Send action. Insert a unique ASCII token at the current caret;
            // deleting exactly that token restores even a pre-existing draft.
            field.typeText(String(marker))
            let typed = enteredText(field)
            let insertedExactly = typed.components(separatedBy: String(marker)).count == 2
                && typed.replacingOccurrences(of: String(marker), with: "") == original
            capture(app, "\(theme) — temporary input before restoration")
            XCTAssertTrue(insertedExactly, "Typing inserts only the probe token into the original draft")
            if insertedExactly {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: marker.count))
                try eventually("Original comment draft restored exactly") { self.enteredText(field) == original }
            } else {
                // Do not blindly delete unrelated text after an unexpected edit.
                // Keep the evidence and stop, with an explicit cleanup failure.
                throw ProbeFailure.unexpectedDraftEdit
            }
            XCTAssertFalse(identified("feed-detail-error", in: app).exists)
            capture(app, "\(theme) — draft restored, no comment sent")
            try closeDiscussion(in: app)
            try openDiscussion(in: app)
            try eventually("Restored draft survives closing and reopening discussion") {
                self.enteredText(self.editor(in: app)) == original
            }
            try closeDiscussion(in: app)
        }
    }

    private enum ProbeFailure: Error {
        case missingNavigation(String)
        case timeout(String)
        case unexpectedDraftEdit
    }

    private func setAppearance(dark: Bool, in app: XCUIApplication) throws {
        let settings = app.buttons["Settings"]
        try require(settings.waitForExistence(timeout: 45) && settings.isHittable,
                    "Settings root is available", in: app)
        settings.tap()
        let appearance = labelled("Appearance", in: app)
        for _ in 0..<5 where !appearance.isHittable { settingsMarginScroll(app) }
        try require(appearance.isHittable, "Appearance row is visible", in: app)
        appearance.tap()
        let night = labelled("Night Mode", in: app)
        for _ in 0..<4 where !night.isHittable { settingsMarginScroll(app) }
        try require(night.exists && night.isHittable, "Night Mode row is visible", in: app)
        let expected = dark ? "On" : "Off"
        if night.value as? String != expected {
            // Native ItemListSwitchItem exposes the row, but the trailing
            // UISwitch owns the actionable point.
            night.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
                .withOffset(CGVector(dx: -44, dy: 0)).tap()
            try eventually("Night Mode is explicitly \(expected)") { night.value as? String == expected }
        }
        edgeBack(app)
        try require(app.buttons["Feed"].waitForExistence(timeout: 10),
                    "Return from appearance settings", in: app)
    }

    private func openDiscussion(in app: XCUIApplication) throws {
        let feed = app.buttons["Feed"]
        try require(feed.waitForExistence(timeout: 15) && feed.isHittable, "Feed tab is available", in: app)
        feed.tap()
        try require(identified("feed-mode-forYou", in: app).waitForExistence(timeout: 10),
                    "Feed timeline loaded", in: app)
        feed.tap() // Explicit native reselect restores the timeline top.
        let comments = identified("feed-comments-local-post-001", in: app)
        let scroll = identified("feed-scroll", in: app)
        try require(scroll.waitForExistence(timeout: 10), "Feed scroll is available", in: app)
        for _ in 0..<8 {
            let viewport = scroll.frame.intersection(app.frame).insetBy(dx: 12, dy: 72)
            if comments.exists && comments.isHittable
                && viewport.contains(CGPoint(x: comments.frame.midX, y: comments.frame.midY)) { break }
            let lower = min(viewport.maxY - 12, viewport.midY + 100)
            let upper = max(viewport.minY + 12, lower - 200)
            let targetAbove = comments.exists && comments.frame.midY < viewport.minY
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: viewport.maxX - 3, dy: targetAbove ? upper : lower))
                .press(forDuration: 0.05, thenDragTo:
                    origin.withOffset(CGVector(dx: viewport.maxX - 3, dy: targetAbove ? lower : upper)))
        }
        try require(comments.exists && comments.isHittable, "First fixture comments are visible", in: app)
        comments.tap()
        try require(identified("feed-detail-close", in: app).waitForExistence(timeout: 10),
                    "Discussion opened", in: app)
    }

    private func closeDiscussion(in app: XCUIApplication) throws {
        let close = identified("feed-detail-close", in: app)
        try require(close.exists && close.isHittable, "Discussion Close is actionable", in: app)
        close.tap()
        try require(close.waitForNonExistence(timeout: 10), "Discussion closed and draft flushed", in: app)
    }

    private func editor(in app: XCUIApplication) -> XCUIElement {
        let textView = app.textViews["feed-comment-field"]
        if textView.exists { return textView }
        let textField = app.textFields["feed-comment-field"]
        if textField.exists { return textField }
        return identified("feed-comment-field", in: app)
    }

    private func enteredText(_ field: XCUIElement) -> String {
        let value = field.value as? String ?? ""
        return value == field.placeholderValue ? "" : value
    }

    private func identified(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func labelled(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func require(_ condition: Bool, _ message: String, in app: XCUIApplication) throws {
        if !condition {
            capture(app, "Navigation failure — " + message)
            XCTFail(message)
            throw ProbeFailure.missingNavigation(message)
        }
    }

    private func eventually(_ message: String, condition: @escaping () -> Bool) throws {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        if XCTWaiter.wait(for: [expectation], timeout: 10) != .completed {
            XCTFail(message)
            throw ProbeFailure.timeout(message)
        }
    }

    private func edgeBack(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo:
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4)))
    }

    private func settingsMarginScroll(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.72))
            .press(forDuration: 0.05, thenDragTo:
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.3)))
    }

    private func capture(_ app: XCUIApplication, _ title: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = title
        screenshot.lifetime = .keepAlways
        add(screenshot)
        attach(app.debugDescription, title: title + " — accessibility")
    }

    private func recordGeometry(_ app: XCUIApplication, field: XCUIElement, capsule: XCUIElement,
                                composer: XCUIElement, title: String) {
        func rect(_ element: XCUIElement) -> [String: Double] {
            let frame = element.frame
            return ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
        }
        var observation: [String: Any] = [
            "innerTextField": rect(field), "inputCapsule": rect(capsule), "composer": rect(composer),
            "capsuleMinimumRequired": 44, "originalTestInnerFieldMinimum": 36,
            "originalTestResultUnchanged": "FAIL",
            "measurement": "XCUI accessibility frame in screen points, not inferred from source constraints",
        ]
        if app.keyboards.firstMatch.exists { observation["keyboard"] = rect(app.keyboards.firstMatch) }
        if let data = try? JSONSerialization.data(withJSONObject: observation, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) { attach(text, title: title) }
    }

    private func attach(_ text: String, title: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
