import XCTest

@MainActor
final class ConversationAttachmentUITests: XCTestCase {
    func testSelectedPhotoCanBeInspectedAndRemovedWithoutLosingCaption() {
        verifyInspection(document: false)
    }

    func testSelectedDocumentCanBeInspectedAndRemovedWithoutLosingCaption() {
        verifyInspection(document: true)
    }

    /// Also run with accessibility text sizing; the category rail scrolls
    /// horizontally while the gallery and its fixed header remain available.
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
        dismissPhotoPickerOnboarding(in: app)
        assertTouchArea(close)
        let filter = app.buttons["attachment-picker-gallery-filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        attachScreenshot(app, name: "Embedded gallery after Photos privacy onboarding")
        XCTAssertTrue(filter.isHittable)
        assertTouchArea(filter)
        filter.tap()
        let videos = app.buttons["Видео"]
        XCTAssertTrue(videos.waitForExistence(timeout: 5))
        videos.tap()
        XCTAssertTrue(waitUntil { filter.label.contains("Видео") },
                      "The gallery header must reflect the selected media filter")
        filter.tap()
        let recents = app.buttons["Недавние"]
        XCTAssertTrue(recents.waitForExistence(timeout: 5))
        recents.tap()
        XCTAssertTrue(waitUntil { filter.label.contains("Недавние") })
        for identifier in [
            "attachment-picker-photos", "attachment-picker-document",
            "attachment-picker-voice", "attachment-picker-video-note",
        ] {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            revealCategory(button, identifier: identifier, in: app)
            XCTAssertTrue(button.isHittable, "Picker action is unreachable: \(identifier)")
            assertTouchArea(button)
        }
        for unsupported in ["Gift", "Gifts", "Подарок", "Подарки", "Wallet", "Кошелёк"] {
            XCTAssertFalse(app.buttons[unsupported].exists,
                           "Unsupported attachment categories must not be advertised")
        }
        attachScreenshot(app, name: "Embedded attachment gallery and supported glass categories")
        XCTAssertTrue(close.isHittable, "Close remains fixed above the gallery")
        close.tap()
        XCTAssertTrue(attach.waitForExistence(timeout: 5))
    }

    func testFilePickerHandoffAndCancellationPreserveAttachmentAndCaption() {
        continueAfterFailure = false
        let app = application(selected: true)
        app.launch()
        dismissNotificationPermission()
        let field = identified("message-composer-field", in: app)
        let preview = app.buttons["pending-attachment-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "Подпись к вложению")
        app.buttons["composer-attachment-button"].tap()
        let close = app.buttons["attachment-picker-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        dismissPhotoPickerOnboarding(in: app)
        let document = app.buttons["attachment-picker-document"]
        XCTAssertTrue(document.waitForExistence(timeout: 5))
        revealCategory(document, identifier: "attachment-picker-document", in: app)
        XCTAssertTrue(document.isHittable)
        document.tap()

        let cancel = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Отмена", "Отменить", "Cancel"])
        ).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8),
                      "The system file picker must open after the attachment sheet closes")
        XCTAssertTrue(waitUntil { !close.exists },
                      "The attachment sheet must finish dismissal before the file picker appears")
        XCTAssertTrue(cancel.isHittable)
        attachScreenshot(app, name: "Attachment sheet hands off to the system file picker")
        cancel.tap()
        XCTAssertTrue(waitUntil { preview.exists && preview.isHittable })
        XCTAssertEqual(field.value as? String, "Подпись к вложению",
                       "Cancelling a new attachment must retain the existing caption")
        XCTAssertTrue(app.buttons["composer-send-button"].isEnabled)
        XCTAssertFalse(close.exists, "The dismissed attachment sheet must not reopen after cancellation")
        attachScreenshot(app, name: "File picker cancellation preserves the selected photo and caption")
    }

    /// Requires at least one local photo in the dedicated test Simulator's
    /// Photos library (seed with simctl addmedia before running this test).
    /// The launch fixture supplies a caption only; its attachment is removed
    /// before testing the real system gallery and file-backed import path.
    func testEmbeddedGalleryPhotoSelectionPreservesCaptionWithoutSending() {
        continueAfterFailure = false
        let app = application(selected: true)
        app.launch()
        dismissNotificationPermission()
        let preview = app.buttons["pending-attachment-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        let field = identified("message-composer-field", in: app)
        let caption = "Подпись к вложению"
        XCTAssertEqual(field.value as? String, caption)
        let publishedCaption = app.staticTexts.matching(NSPredicate(format: "label == %@", caption))
        let initialCaptionCount = publishedCaption.count
        app.buttons["pending-attachment-remove"].tap()
        XCTAssertTrue(waitUntil { !preview.exists })
        XCTAssertEqual(field.value as? String, caption)

        app.buttons["composer-attachment-button"].tap()
        let close = app.buttons["attachment-picker-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        dismissPhotoPickerOnboarding(in: app)
        let filter = app.buttons["attachment-picker-gallery-filter"]
        let galleryCategory = app.buttons["attachment-picker-photos"]
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        XCTAssertTrue(galleryCategory.waitForExistence(timeout: 5))
        XCTAssertTrue(filter.isHittable)
        let window = app.windows.firstMatch
        // Match the user-facing accessibility description, not PhotosUI's
        // private grid identifiers or an assumed number of collection cells.
        let photos = app.images.matching(NSPredicate(
            format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
            "Фотография,", "Photo,"
        ))
        var selectedPhoto: XCUIElement?
        XCTAssertTrue(waitUntil(timeout: 10) {
            let viewport = window.frame
            let headerBottom = max(close.frame.maxY, filter.frame.maxY)
            let categoriesTop = galleryCategory.frame.minY
            selectedPhoto = photos.allElementsBoundByIndex.first { photo in
                let frame = photo.frame
                return frame.width >= 44 && frame.height >= 44
                    && viewport.contains(frame)
                    && frame.minY >= headerBottom && frame.maxY <= categoriesTop
            }
            return selectedPhoto != nil
        }, "A seeded local photo must be fully visible between the gallery header and category rail")
        guard let selectedPhoto else { return }
        attachScreenshot(app, name: "Real Photos library before single-item attachment selection")
        if selectedPhoto.isHittable {
            selectedPhoto.tap()
        } else {
            // Observed iOS 26 PhotosUI AX quirk: a visible image can have an
            // invalid activation point. Tap only the verified image's center.
            let frame = selectedPhoto.frame
            let origin = window.frame.origin
            window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX - origin.x,
                                     dy: frame.midY - origin.y)).tap()
        }

        XCTAssertTrue(waitUntil(timeout: 12) {
            !close.exists && preview.exists && preview.isHittable
                && app.buttons["composer-send-button"].isEnabled
        }, "One continuous gallery selection must finish import and return to the pending preview")
        XCTAssertEqual(app.buttons.matching(identifier: "pending-attachment-preview").count, 1)
        XCTAssertEqual(field.value as? String, caption)
        XCTAssertEqual(publishedCaption.count, initialCaptionCount,
                       "Picking a photo must not create a sent message")
        assertTouchArea(preview)
        preview.tap()
        let inspectionClose = app.buttons["selected-attachment-preview-close"]
        XCTAssertTrue(inspectionClose.waitForExistence(timeout: 8))
        XCTAssertTrue(identified("selected-attachment-preview-content", in: app)
            .waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Предпросмотр недоступен"].exists)
        attachScreenshot(app, name: "Selected Photos item opens in attachment inspection")
        inspectionClose.tap()
        XCTAssertTrue(waitUntil { preview.exists && preview.isHittable })
        XCTAssertEqual(field.value as? String, caption)
        app.buttons["pending-attachment-remove"].tap()
        XCTAssertTrue(waitUntil { !preview.exists })
        XCTAssertEqual(field.value as? String, caption)
        XCTAssertTrue(app.buttons["composer-send-button"].isEnabled)
        XCTAssertEqual(publishedCaption.count, initialCaptionCount,
                       "Inspecting and removing a photo must leave the caption unsent")
        attachScreenshot(app, name: "Gallery photo removed while its caption remains an unsent draft")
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
        // Wait for native sheet/onboarding transitions before measuring the
        // visible touch target in screen coordinates.
        XCTAssertTrue(waitUntil {
            element.frame.width >= 44 && element.frame.height >= 44
        }, "The settled control must provide a 44-point touch target")
        XCTAssertGreaterThanOrEqual(element.frame.width, 44)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44)
    }

    private func revealCategory(
        _ button: XCUIElement,
        identifier: String,
        in app: XCUIApplication
    ) {
        let rail = app.scrollViews.containing(.button, identifier: identifier).firstMatch
        for _ in 0..<4 {
            let window = app.windows.firstMatch.frame
            let frame = button.frame
            if button.isHittable, frame.minX >= window.minX,
               frame.maxX <= window.maxX { return }
            XCTAssertTrue(rail.exists, "Attachment actions must live in the horizontal category rail")
            if frame.minX < window.minX {
                rail.swipeRight()
            } else {
                rail.swipeLeft()
            }
        }
        XCTAssertTrue(app.windows.firstMatch.frame.contains(button.frame),
                      "The complete category touch target must be revealable")
    }

    /// PhotosUI renders its privacy onboarding out of process, but its remote
    /// accessibility descendants are exposed through the host application.
    /// Accept only Photos' identified privacy screen, never a generic OK alert.
    private func dismissPhotoPickerOnboarding(in app: XCUIApplication) {
        let icon = app.images["PickerOnboardingViewIcon"]
        let explanation = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS[cd] %@ OR (label CONTAINS[cd] %@ AND label CONTAINS[cd] %@)",
            "Частный доступ", "private", "photo"
        )).firstMatch
        let proceed = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["ОК", "OK", "Продолжить", "Continue"])
        ).firstMatch
        if icon.waitForExistence(timeout: 3) || explanation.exists {
            XCTAssertTrue(proceed.waitForExistence(timeout: 3),
                          "The Photos privacy explanation must offer its acknowledgement action")
            XCTAssertTrue(proceed.isHittable)
            proceed.tap()
            XCTAssertTrue(waitUntil { !icon.exists && !explanation.exists && !proceed.exists },
                          "Photos onboarding must finish before interacting with the embedded gallery")
        }
        XCTAssertFalse(app.alerts.firstMatch.exists,
                       "An unexpected alert must be investigated instead of silently dismissed")
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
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

    private func waitUntil(timeout: TimeInterval = 5, _ predicate: @escaping () -> Bool) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in predicate() }, object: nil
        )], timeout: timeout) == .completed
    }
}
