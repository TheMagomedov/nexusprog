import XCTest

@MainActor
final class MediaMessageUITests: XCTestCase {
    func testLocalVoicePlaysSeeksAndKeepsSeparateTouchTargets() {
        let app = launch()
        let play = app.buttons["message-audio-play"]
        let rate = app.buttons["message-audio-rate"]
        let seek = app.sliders["message-audio-seek"]
        let seekArea = app.otherElements["message-audio-seek-area"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        XCTAssertTrue(rate.isHittable)
        XCTAssertTrue(seek.isHittable)
        XCTAssertTrue(seekArea.exists)
        for control in [play, rate, seekArea] {
            // AX converts scaled coordinates to Double; a 44 pt control may
            // round to 43.99999999999994 on the simulator.
            XCTAssertGreaterThanOrEqual(control.frame.width, 44 - 0.01)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44 - 0.01)
        }
        XCTAssertLessThanOrEqual(play.frame.maxX, seekArea.frame.minX)
        XCTAssertLessThanOrEqual(seekArea.frame.maxX, rate.frame.minX)
        XCTAssertEqual(app.staticTexts["message-audio-duration"].label, "0:30")

        play.tap()
        XCTAssertTrue(waitUntil { play.label == "Пауза" })
        XCTAssertTrue(waitUntil {
            let duration = app.staticTexts["message-audio-duration"].label
            return duration.contains(" / 0:30") && !duration.hasPrefix("0:00")
        }, "The AVPlayer position must advance, not just change the play icon")
        rate.tap()
        XCTAssertEqual(rate.value as? String, "1.5×")
        rate.tap()
        XCTAssertEqual(rate.value as? String, "2×")
        seek.adjust(toNormalizedSliderPosition: 0.5)
        assertSeekDidNotNavigateOrReply(in: app)
        XCTAssertTrue(waitUntil {
            let position = String(app.staticTexts["message-audio-duration"].label.prefix(4))
            return position >= "0:12" && position <= "0:25"
        })
        play.tap()
        XCTAssertTrue(waitUntil { play.label == "Воспроизвести" })
        // The native slider's AX frame stays at its intrinsic height. Prove
        // the additional 44 pt surface really seeks, outside that old frame.
        XCTAssertLessThan(seekArea.frame.minY + 2, seek.frame.minY)
        seekArea.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 2)).tap()
        assertSeekDidNotNavigateOrReply(in: app)
        XCTAssertTrue(waitUntil {
            (21...23).contains(self.elapsedSeconds(in: app))
        }, "A tap in the upper touch extension must actually seek the player")
        let dragStart = seekArea.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 2))
        let dragEnd = seekArea.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0))
            .withOffset(CGVector(dx: 0, dy: 2))
        dragStart.press(forDuration: 0.05, thenDragTo: dragEnd)
        assertSeekDidNotNavigateOrReply(in: app)
        XCTAssertTrue(waitUntil {
            (11...13).contains(self.elapsedSeconds(in: app))
        }, "Dragging in the 44 pt surface must commit the new playback position")
        XCTAssertEqual(rate.value as? String, "2×")
        XCTAssertEqual(play.label, "Воспроизвести")
        keepScreenshot(app, name: "Local voice playback and waveform")

        // Excluding player controls must not disable ordinary navigation.
        let backStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.30))
        let backEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.30))
        backStart.press(forDuration: 0.05, thenDragTo: backEnd)
        XCTAssertTrue(app.buttons["chat-row-preview-alexandra"].waitForExistence(timeout: 8))
    }

    func testLocalVideoNotePlaysMutesAndReopensPaused() {
        let app = launch(dark: true)
        let play = app.buttons["message-video-note-play"]
        let mute = app.buttons["message-video-note-mute"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        XCTAssertTrue(play.isHittable)
        XCTAssertTrue(mute.isHittable)
        XCTAssertGreaterThanOrEqual(mute.frame.width, 44)
        XCTAssertGreaterThanOrEqual(mute.frame.height, 44)
        XCTAssertEqual(play.label, "Воспроизвести видеокружок")
        play.tap()
        XCTAssertTrue(waitUntil {
            play.label == "Приостановить видеокружок"
                && (play.value as? String)?.hasPrefix("Со звуком") == true
                && self.progress(of: play) > 0
        }, "Generated MP4 must decode and advance its actual playback ring")
        mute.tap()
        XCTAssertTrue(waitUntil { (play.value as? String)?.hasPrefix("Без звука") == true })
        play.tap()
        XCTAssertTrue(waitUntil { play.label == "Воспроизвести видеокружок" })
        play.tap()
        XCTAssertTrue(waitUntil {
            play.label == "Приостановить видеокружок"
                && (play.value as? String)?.hasPrefix("Без звука") == true
        }, "An explicit mute choice must survive pause/resume")
        keepScreenshot(app, name: "Local circular video playing muted")

        app.buttons["conversation-back-button"].tap()
        let chat = app.buttons["chat-row-preview-alexandra"]
        XCTAssertTrue(chat.waitForExistence(timeout: 8))
        XCTAssertTrue(chat.isHittable)
        chat.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertEqual(play.label, "Воспроизвести видеокружок",
                       "Leaving the conversation stops playback; reopening must not autoplay")
    }

    func testUnavailableLocalVideoCanBeRetriedWithoutChangingTheMessage() {
        let app = launch(unavailable: true)
        let retry = app.buttons["Медиа недоступно. Повторить загрузку"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["message-video-note-play"].exists)
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        let play = app.buttons["message-video-note-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertTrue(retry.waitForNonExistence(timeout: 5))
        play.tap()
        XCTAssertTrue(waitUntil { self.progress(of: play) > 0 })
    }

    private func launch(dark: Bool = false, unavailable: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-chat",
            "--nexus-ui-preview-media-messages", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU",
        ]
        if !dark { app.launchArguments.append("--nexus-ui-preview-light") }
        if unavailable { app.launchArguments.append("--nexus-ui-preview-media-unavailable") }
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

    private func progress(of element: XCUIElement) -> Int {
        let value = element.value as? String ?? ""
        return Int(value.split(separator: ",").last?
            .trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "") ?? "") ?? 0
    }

    private func elapsedSeconds(in app: XCUIApplication) -> Int {
        let value = app.staticTexts["message-audio-duration"].label
            .split(separator: " ").first ?? ""
        let parts = value.split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : -1
    }

    private func assertSeekDidNotNavigateOrReply(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["conversation-back-button"].exists,
                      "Audio scrubbing must not activate the wide-area back gesture")
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(identifier: "reply-composer-panel").firstMatch.exists,
            "Reverse audio scrubbing must not activate swipe-to-reply")
    }

    private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in condition() }, object: nil
        )], timeout: 8) == .completed
    }

    private func keepScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
