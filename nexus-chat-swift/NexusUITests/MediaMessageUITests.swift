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
        XCTAssertTrue(app.otherElements["audio-mini-player"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["audio-mini-play"].label, "Продолжить воспроизведение")
        XCTAssertEqual(app.buttons["audio-mini-rate"].value as? String, "2×")
    }

    func testVoiceContinuesInMiniPlayerAndReopensTheSamePosition() {
        let app = launch()
        let play = app.buttons["message-audio-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        play.tap()
        XCTAssertTrue(waitUntil { self.elapsedSeconds(in: app) >= 1 })
        app.buttons["conversation-back-button"].tap()

        let mini = app.otherElements["audio-mini-player"]
        let miniPlay = app.buttons["audio-mini-play"]
        let miniOpen = app.buttons["audio-mini-open"]
        let miniRate = app.buttons["audio-mini-rate"]
        let miniClose = app.buttons["audio-mini-close"]
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        XCTAssertEqual(miniPlay.label, "Пауза")
        let leavingPosition = elapsedSeconds(miniOpen.value as? String ?? "")
        XCTAssertTrue(waitUntil {
            self.elapsedSeconds(miniOpen.value as? String ?? "") > leavingPosition
        }, "The same AVPlayer must advance after the conversation is destroyed")
        miniPlay.tap()
        XCTAssertTrue(waitUntil { miniPlay.label == "Продолжить воспроизведение" })
        let pausedPosition = elapsedSeconds(miniOpen.value as? String ?? "")
        XCTAssertGreaterThan(pausedPosition, 0)
        for control in [miniPlay, miniOpen, miniRate, miniClose] {
            XCTAssertTrue(control.isHittable)
            XCTAssertGreaterThanOrEqual(control.frame.width, 44 - 0.01)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44 - 0.01)
            XCTAssertTrue(app.frame.contains(control.frame))
        }
        XCTAssertLessThanOrEqual(miniPlay.frame.maxX, miniOpen.frame.minX + 0.01)
        XCTAssertLessThanOrEqual(miniOpen.frame.maxX, miniRate.frame.minX + 0.01)
        XCTAssertLessThanOrEqual(miniRate.frame.maxX, miniClose.frame.minX + 0.01)
        assertMiniPlayerIsAboveChatListHeader(in: app)
        miniRate.tap()
        XCTAssertEqual(miniRate.value as? String, "1.5×")
        keepScreenshot(app, name: "Retained voice in the shell mini-player")

        miniOpen.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        XCTAssertEqual(play.label, "Воспроизвести")
        XCTAssertEqual(app.buttons["message-audio-rate"].value as? String, "1.5×")
        XCTAssertEqual(elapsedSeconds(in: app), pausedPosition,
                       "Reopening must reuse the paused item and its position")
        play.tap()
        XCTAssertTrue(waitUntil { self.elapsedSeconds(in: app) > pausedPosition })
        app.buttons["conversation-back-button"].tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        XCTAssertEqual(miniPlay.label, "Пауза")
        assertMiniPlayerIsAboveChatListHeader(in: app)
        miniClose.tap()
        XCTAssertTrue(mini.waitForNonExistence(timeout: 5))
        app.buttons["chat-row-preview-alexandra"].tap()
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        XCTAssertEqual(play.label, "Воспроизвести")
        XCTAssertEqual(app.staticTexts["message-audio-duration"].label, "0:30")
        XCTAssertEqual(app.buttons["message-audio-rate"].value as? String, "1×")
    }

    func testStartingVideoPausesRetainedVoiceInsteadOfOverlappingIt() {
        let app = launch(dark: true)
        let audio = app.buttons["message-audio-play"]
        let video = app.buttons["message-video-note-play"]
        XCTAssertTrue(audio.waitForExistence(timeout: 20))
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        audio.tap()
        XCTAssertTrue(waitUntil { self.elapsedSeconds(in: app) > 0 })
        video.tap()
        XCTAssertTrue(waitUntil { self.progress(of: video) > 0 })
        XCTAssertEqual(audio.label, "Воспроизвести")
        audio.tap()
        XCTAssertTrue(waitUntil { audio.label == "Пауза" })
        XCTAssertEqual(video.label, "Воспроизвести видеокружок")
        app.buttons["conversation-back-button"].tap()
        XCTAssertTrue(app.otherElements["audio-mini-player"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["audio-mini-play"].label, "Пауза")
        app.buttons["audio-mini-close"].tap()
    }

    func testMiniPlayerSupportsLargestAccessibilityTextInEnglishAndDarkTheme() {
        let app = launch(dark: true, english: true, accessibilityText: true)
        let play = app.buttons["message-audio-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 20))
        XCTAssertTrue(play.isHittable)
        XCTAssertEqual(play.label, "Play", "The isolated account must have an explicit English app preference")
        play.tap()
        XCTAssertTrue(waitUntil { self.elapsedSeconds(in: app) >= 1 })
        app.buttons["conversation-back-button"].tap()

        let mini = app.otherElements["audio-mini-player"]
        let miniPlay = app.buttons["audio-mini-play"]
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        XCTAssertEqual(miniPlay.label, "Pause")
        miniPlay.tap()
        XCTAssertTrue(waitUntil { miniPlay.label == "Resume playback" })
        let controls = [miniPlay, app.buttons["audio-mini-open"],
                        app.buttons["audio-mini-rate"], app.buttons["audio-mini-close"]]
        for control in controls {
            XCTAssertTrue(control.isHittable)
            XCTAssertGreaterThanOrEqual(control.frame.width, 44 - 0.01)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44 - 0.01)
            XCTAssertTrue(app.frame.contains(control.frame))
        }
        for index in controls.indices {
            for otherIndex in controls.indices where otherIndex > index {
                XCTAssertFalse(controls[index].frame.insetBy(dx: 0.01, dy: 0.01)
                    .intersects(controls[otherIndex].frame), "Every player action needs a separate hit area")
            }
        }
        let open = controls[1]
        XCTAssertGreaterThanOrEqual(open.frame.width, mini.frame.width - 30)
        for action in [controls[0], controls[2], controls[3]] {
            XCTAssertLessThanOrEqual(open.frame.maxY, action.frame.minY)
        }
        let time = app.staticTexts["audio-mini-time"]
        XCTAssertTrue(time.exists, "Large text must keep playback time on its own visible line")
        XCTAssertTrue(time.isHittable)
        XCTAssertEqual(time.label, open.value as? String)
        XCTAssertTrue(time.label.contains(" / 0:30"))
        XCTAssertTrue(mini.frame.contains(time.frame))
        XCTAssertLessThanOrEqual(time.frame.maxY, miniPlay.frame.minY)
        XCTAssertTrue(controls[1].label.hasPrefix("Open message in"))
        XCTAssertEqual(controls[2].label, "Playback speed")
        XCTAssertEqual(controls[3].label, "Close player")
        assertMiniPlayerIsAboveChatListHeader(in: app, english: true)
        keepScreenshot(app, name: "Mini-player with maximum accessibility text in English")
        controls[2].tap()
        XCTAssertEqual(controls[2].value as? String, "1.5×")
        controls[3].tap()
        XCTAssertTrue(mini.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chat-list-stories-toggle"].isHittable)
    }

    func testCommentRecordingPausesRetainedVoiceAndAllowsExplicitResume() {
        let app = launch()
        let voice = app.buttons["message-audio-play"]
        XCTAssertTrue(voice.waitForExistence(timeout: 20))
        voice.tap()
        XCTAssertTrue(waitUntil { self.elapsedSeconds(in: app) >= 1 })
        app.buttons["conversation-back-button"].tap()
        let miniPlay = app.buttons["audio-mini-play"]
        let miniOpen = app.buttons["audio-mini-open"]
        XCTAssertTrue(miniPlay.waitForExistence(timeout: 8))
        XCTAssertEqual(miniPlay.label, "Пауза")

        app.tabBars.buttons["Лента"].tap()
        let post = app.buttons["feed-post-open-local-post-001"]
        XCTAssertTrue(post.waitForExistence(timeout: 8))
        XCTAssertTrue(post.isHittable)
        post.tap()
        let microphone = app.buttons["feed-comment-microphone"]
        XCTAssertTrue(microphone.waitForExistence(timeout: 5))
        microphone.tap()
        allowMicrophoneIfRequested(in: app)
        let stop = app.buttons["feed-comment-record-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        XCTAssertTrue(waitUntil {
            let elapsed = app.staticTexts["feed-comment-record-elapsed"]
            return stop.isEnabled && elapsed.exists
                && !["0:00 / 2:00", "0:01 / 2:00"].contains(elapsed.label)
        }, "The comment must acquire the microphone and record real audio")
        stop.tap()
        XCTAssertTrue(app.otherElements["feed-comment-selected-voice"].waitForExistence(timeout: 10))
        let close = app.buttons["feed-detail-close"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))

        XCTAssertTrue(miniPlay.waitForExistence(timeout: 5))
        XCTAssertEqual(miniPlay.label, "Продолжить воспроизведение")
        let pausedPosition = elapsedSeconds(miniOpen.value as? String ?? "")
        XCTAssertGreaterThan(pausedPosition, 0)
        XCTAssertLessThan(pausedPosition, 30,
                          "The recording must interrupt the track before its natural end")
        miniPlay.tap()
        XCTAssertTrue(waitUntil {
            self.elapsedSeconds(miniOpen.value as? String ?? "") > pausedPosition
        }, "Explicit resume must continue the same retained voice after recording")
        app.buttons["audio-mini-close"].tap()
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

    private func assertMiniPlayerIsAboveChatListHeader(
        in app: XCUIApplication, english: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let mini = app.otherElements["audio-mini-player"]
        // The stories toggle is the real title button. Its child Text may be
        // merged into that button by accessibility, so inspect the control.
        let headerControls = [
            app.buttons["chat-list-stories-toggle"],
            app.buttons[english ? "Edit" : "Изм."],
            app.buttons[english ? "New message or contact" : "Новое сообщение или контакт"],
        ]
        for control in headerControls {
            XCTAssertTrue(control.waitForExistence(timeout: 5), file: file, line: line)
            XCTAssertTrue(control.isHittable, file: file, line: line)
            XCTAssertTrue(app.frame.contains(control.frame), file: file, line: line)
            XCTAssertLessThanOrEqual(
                mini.frame.maxY, control.frame.minY + 0.01,
                "The mini-player must occupy its own row above the chat title and actions",
                file: file, line: line
            )
        }
    }

    private func allowMicrophoneIfRequested(in app: XCUIApplication) {
        for owner in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let alert = owner.alerts.firstMatch
            guard alert.waitForExistence(timeout: 1) else { continue }
            let microphone = alert.staticTexts.matching(NSPredicate(
                format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "микрофон", "microphone"
            )).firstMatch
            guard microphone.exists else { continue }
            for label in ["Разрешить", "Allow", "OK", "ОК"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return
            }
        }
    }

    private func launch(
        dark: Bool = false, unavailable: Bool = false,
        english: Bool = false, accessibilityText: Bool = false
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--nexus-ui-preview", "--nexus-ui-auth-signed-out", "--nexus-ui-preview-chat",
            "--nexus-ui-preview-media-messages", "-AppleLanguages", english ? "(en)" : "(ru)",
            "-AppleLocale", english ? "en_US" : "ru_RU",
        ]
        if accessibilityText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        // AppleLanguages sets the process language; the app's profile uses its
        // own persisted choice. Seed that choice through the existing isolated
        // bootstrap, just as the other English design scenarios do.
        if english { app.launchArguments.append("--nexus-ui-auth-language-en") }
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
        elapsedSeconds(app.staticTexts["message-audio-duration"].label)
    }

    private func elapsedSeconds(_ label: String) -> Int {
        let value = label.split(separator: " ").first ?? ""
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
