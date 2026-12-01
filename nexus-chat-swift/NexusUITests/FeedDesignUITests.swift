import XCTest

@MainActor
final class FeedDesignUITests: XCTestCase {
    private let firstPostID = "local-post-001"
    private let firstPostTitle = "Меньше решений на одном экране"

    func testEnglishInterestsAuthorAndLibraryPreserveLocalChoicesAfterRestart() {
        continueAfterFailure = false
        let app = application(english: true)
        launch(app)
        openInterests(in: app)
        XCTAssertTrue(app.navigationBars["My interests"].exists)
        let design = app.buttons["feed-interest-design"]
        XCTAssertTrue(design.label.contains("Design"))
        design.tap()
        assertEventually("An English interest selection must change the persisted preference") { design.isSelected }
        XCTAssertEqual(app.buttons["feed-interests-done"].label, "Done")
        app.buttons["feed-interests-done"].tap()

        openFirstCommunity(in: app)
        XCTAssertTrue(app.navigationBars["Community"].exists)
        let follow = app.buttons["feed-community-follow"]
        XCTAssertEqual(follow.label, "Follow community")
        follow.tap()
        assertEventually("Community follow must update independently in English") { follow.label == "Following community" }
        XCTAssertEqual(app.buttons["feed-author-follow"].label, "Follow author")
        app.buttons["feed-author-close"].tap()
        assertEventually("Wait for the author sheet to close") { app.buttons["feed-library"].isHittable }

        app.buttons["feed-library"].tap()
        XCTAssertTrue(app.buttons["feed-library-create"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["feed-library-create"].label, "Create collection")
        app.buttons["feed-library-create"].tap()
        let alert = app.alerts["New collection"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let name = alert.textFields["Name"]
        name.tap()
        // Authored names must not be translated, even when they equal a UI key.
        let collectionName = "Сохранить"
        name.typeText(collectionName)
        alert.buttons["Create"].tap()
        XCTAssertTrue(app.buttons[collectionName].waitForExistence(timeout: 5))
        screenshot(app, name: "English feed library preserves authored collection names")
        app.buttons["feed-library-close"].tap()

        app.terminate()
        launch(app)
        openInterests(in: app)
        XCTAssertTrue(design.isSelected)
        XCTAssertTrue(app.navigationBars["My interests"].exists)
        app.buttons["feed-interests-done"].tap()
        openFirstCommunity(in: app)
        XCTAssertEqual(follow.label, "Following community")
        XCTAssertEqual(app.buttons["feed-author-follow"].label, "Follow author")
        app.buttons["feed-author-close"].tap()
        assertEventually("Wait for the restored author sheet to close") { app.buttons["feed-library"].isHittable }
        app.buttons["feed-library"].tap()
        XCTAssertTrue(app.buttons[collectionName].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["feed-library-close"].label, "Close")
    }

    func testEnglishReportValidationAndModerationKeepAuthoredNotesUntranslated() {
        continueAfterFailure = false
        let app = application(light: false, english: true)
        launch(app)
        let menu = app.buttons["feed-post-menu-" + firstPostID]
        reveal(menu, in: app)
        menu.tap()
        XCTAssertTrue(app.buttons["Report"].waitForExistence(timeout: 5))
        app.buttons["Report"].tap()
        let note = identified("feed-report-note", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Report"].exists)
        XCTAssertTrue(identified("feed-report-reason", in: app).label.contains("Reason"))
        XCTAssertEqual(app.buttons["feed-report-submit"].label, "Save")
        let authoredNote = "Сохранить"
        note.tap()
        note.typeText(authoredNote)
        app.buttons["feed-report-submit"].tap()
        XCTAssertTrue(app.buttons["feed-report-submit"].waitForNonExistence(timeout: 5))

        reveal(menu, in: app)
        menu.tap()
        app.buttons["Report"].tap()
        let submit = app.buttons["feed-report-submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        submit.tap()
        XCTAssertTrue(app.staticTexts["This report is already awaiting review."].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["feed-report-cancel"].label, "Cancel")
        app.buttons["feed-report-cancel"].tap()

        assertEventually("Wait for the report sheet to close") { app.buttons["feed-settings"].isHittable }
        app.buttons["feed-settings"].tap()
        app.buttons["feed-menu-dashboard"].tap()
        XCTAssertTrue(app.navigationBars["Workspace"].waitForExistence(timeout: 5))
        let report = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "feed-report-row-")).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        XCTAssertTrue(report.label.contains("Spam") && report.label.contains("New") && report.label.contains(authoredNote))
        report.tap()
        let decision = app.textFields["feed-decision-note"]
        XCTAssertTrue(decision.waitForExistence(timeout: 5))
        XCTAssertEqual(decision.label, "Explain the decision")
        let authoredDecision = "Объяснение остаётся без перевода"
        decision.tap()
        decision.typeText(authoredDecision)
        XCTAssertEqual(decision.label, "Explain the decision", "VoiceOver must retain the field purpose after the placeholder disappears")
        let saveDecision = app.buttons["feed-decision-submit"]
        reveal(saveDecision, in: app)
        XCTAssertEqual(saveDecision.label, "Save decision")
        saveDecision.tap()
        XCTAssertTrue(saveDecision.waitForNonExistence(timeout: 5))
        assertEventually("Moderation must change the stored report status") { report.label.contains("Dismissed") }
        let sections = identified("feed-dashboard-section", in: app)
        sections.tap()
        app.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["Decision history"].waitForExistence(timeout: 5))
        let preserved = app.staticTexts[authoredDecision]
        reveal(preserved, in: app)
        XCTAssertTrue(preserved.isHittable)
        XCTAssertTrue(app.staticTexts["Report dismissed"].exists)
        screenshot(app, name: "English moderation keeps user supplied notes unchanged")
    }

    func testFeedInLightThemeKeepsHeaderAndPostActionsInsideViewport() {
        verifyFeedViewport(light: true)
    }

    func testFeedInDarkThemeKeepsHeaderAndPostActionsInsideViewport() {
        verifyFeedViewport(light: false)
    }

    func testMaximumAccessibilityTextKeepsHeaderActionsAndCategorySelectionUsable() {
        verifyMaximumAccessibilityHeader(light: true, english: false)
    }

    func testEnglishDarkMaximumAccessibilityTextKeepsTwoTabsAndCategorySelectionUsable() {
        verifyMaximumAccessibilityHeader(light: false, english: true)
    }

    func testEnglishGlassHeaderSearchAndFloatingComposePreserveTheSelectedFeed() {
        continueAfterFailure = false
        let app = application(light: false, english: true)
        launch(app)
        assertFeedHeader(in: app, english: true)
        let following = app.buttons["feed-mode-subscriptions"]
        let forYou = app.buttons["feed-mode-forYou"]
        following.tap()
        assertEventually("Following must select its actual empty subscription feed") {
            following.isSelected && !forYou.isSelected
                && app.staticTexts["Your authors will appear here"].exists
        }

        // Search is independent of the selected reading feed: a global result
        // must not subscribe to its author or replace the Following query.
        searchFeed(for: firstPostTitle, in: app)
        let result = app.buttons["feed-post-open-" + firstPostID]
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertTrue(result.label.contains(firstPostTitle))
        XCTAssertEqual(app.buttons["scoped-search-close"].label, "Close search")
        XCTAssertFalse(app.buttons["feed-compose"].isHittable,
                       "The root floating action must not intercept the detached search")
        searchFeed(for: "nexus_missing_header_result_8843", in: app)
        XCTAssertTrue(app.staticTexts["No posts found"].waitForExistence(timeout: 8))
        XCTAssertFalse(result.exists)
        let clear = app.buttons["Clear search"]
        assertControl(clear, in: app)
        clear.tap()
        XCTAssertTrue(identified("feed-search-discovery", in: app).waitForExistence(timeout: 8),
                      "Clearing search must restore the browsing choices for an empty query")
        searchFeed(for: firstPostTitle, in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 8), "A new search must restore the matching publication")
        closeFeedSearch(in: app)
        XCTAssertTrue(app.tabBars.buttons["Feed"].isSelected)
        XCTAssertTrue(following.isSelected)
        XCTAssertTrue(app.staticTexts["Your authors will appear here"].exists)
        forYou.tap()
        assertEventually("Returning to For You must restore posts and selected accessibility traits") {
            forYou.isSelected && !following.isSelected && result.exists
        }
        assertFeedHeader(in: app, english: true)
        screenshot(app, name: "English dark feed with two glass tabs and floating compose")
        openAndCloseEmptyComposer(in: app, english: true)

        app.buttons["feed-library"].tap()
        let closeLibrary = app.buttons["feed-library-close"]
        XCTAssertTrue(closeLibrary.waitForExistence(timeout: 5))
        XCTAssertEqual(closeLibrary.label, "Close")
        closeLibrary.tap()
        XCTAssertTrue(closeLibrary.waitForNonExistence(timeout: 5))
        openInterests(in: app)
        XCTAssertTrue(app.navigationBars["My interests"].exists)
        app.buttons["feed-interests-done"].tap()
        assertEventually("Closing pinned destinations must leave the floating compose action usable") {
            app.buttons["feed-compose"].isHittable
        }
    }

    func testFloatingComposeLeavesTheLastPublicationActionsReachable() {
        continueAfterFailure = false
        let app = application(light: false)
        launch(app)
        let feed = app.scrollViews["feed-scroll"]
        let share = feed.buttons["feed-share-local-post-024"]
        let compose = app.buttons["feed-compose"]
        // Traverse the real paginated catalogue: the last footer must remain
        // reachable above the floating button when no more content follows it.
        for _ in 0..<36 {
            if share.exists && share.isHittable {
                let frame = share.frame
                if frame.minY >= app.otherElements["feed-header"].frame.maxY + 1,
                   frame.maxY <= app.tabBars.firstMatch.frame.minY - 1,
                   !frame.intersects(compose.frame) { break }
            }
            feed.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.75))
                .press(forDuration: 0.05,
                       thenDragTo: feed.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.32)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        assertControl(compose, in: app)
        for prefix in ["feed-like-", "feed-comments-", "feed-save-", "feed-share-"] {
            let action = feed.buttons[prefix + "local-post-024"]
            assertControl(action, in: app)
            XCTAssertFalse(action.frame.intersects(compose.frame),
                           "The last publication's action must be reachable without hitting compose")
            XCTAssertLessThanOrEqual(action.frame.maxY, app.tabBars.firstMatch.frame.minY + 1)
        }
        share.tap()
        let cancel = app.buttons["feed-share-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 8), "The last share action must open sharing, not the composer")
        XCTAssertFalse(app.buttons["feed-compose-close"].exists)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        assertEventually("Closing the last publication's share returns to the same footer") { share.isHittable }
        screenshot(app, name: "Last feed publication actions remain above floating compose")
    }

    func testPublicationAndCommentSurviveRestartInSameIsolatedAccount() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        let title = "Публикация для повторного запуска"
        let body = "Сохраняем полезную мысль на этом устройстве."
        publish(title: title, body: body, in: app)
        findPost(title: title, in: app).tap()
        addComment("Комментарий остаётся после перезапуска", in: app)
        closeDetail(in: app)

        // Keep the exact run UUID: a fresh app process must load disk state,
        // not a newly seeded fixture or the previous SwiftUI store instance.
        app.terminate()
        launch(app)
        let restored = findPost(title: title, in: app)
        XCTAssertTrue(restored.label.contains(body))
        restored.tap()
        let comment = app.staticTexts["Комментарий остаётся после перезапуска"]
        reveal(comment, in: app)
        XCTAssertTrue(comment.isHittable)
        XCTAssertFalse(identified("feed-detail-error", in: app).exists)
        screenshot(app, name: "Feed publication and comment restored")
        closeDetail(in: app)
    }

    func testQuestionCanAcceptAndUnacceptItsAnswer() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        let title = "Как сохранить удобный порядок заметок?"
        publish(title: title, body: "Проверяем обсуждение нового вопроса.", question: true, in: app)
        findPost(title: title, in: app).tap()
        addComment("Собрать отдельную подборку по теме.", in: app)
        let accept = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "feed-accept-answer-"
        )).firstMatch
        reveal(accept, in: app)
        XCTAssertEqual(accept.label, "Принять ответ")
        accept.tap()
        assertEventually("Answer acceptance must change the actual comment action") {
            accept.label == "Снять отметку" && accept.isEnabled
        }
        XCTAssertTrue(app.staticTexts["Ответ принят"].waitForExistence(timeout: 5))
        accept.tap()
        assertEventually("Unaccepting must restore the question's unresolved state") {
            accept.label == "Принять ответ" && !app.staticTexts["Ответ принят"].exists
        }
        closeDetail(in: app)
    }

    func testCommentDraftAndStickerSurviveDismissalAndRestartBeforeSingleSubmission() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        app.buttons["feed-post-open-" + firstPostID].tap()
        let field = identified("feed-comment-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let draft = "Фото и стикеры делают обсуждение живее"
        field.typeText(draft)
        chooseCommentSticker(in: app)
        let remove = app.buttons["feed-comment-sticker-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        assertControl(remove, in: app)
        closeDetail(in: app)
        app.buttons["feed-post-open-" + firstPostID].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, draft)
        XCTAssertTrue(remove.exists, "Closing the sheet must retain the selected sticker")
        closeDetail(in: app)

        app.terminate()
        launch(app)
        app.buttons["feed-post-open-" + firstPostID].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, draft)
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "Comment attachments must survive a new process")
        app.buttons["feed-comment-send"].tap()
        assertEventually("Submission clears the saved draft and re-enables an empty composer") {
            !remove.exists && app.buttons["feed-comment-microphone"].exists
                && (field.value as? String) != draft
        }
        let content = identified("feed-detail-content", in: app)
        let published = content.staticTexts[draft]
        reveal(published, in: app)
        XCTAssertEqual(content.staticTexts.matching(NSPredicate(format: "label == %@", draft)).count, 1)
        let sticker = content.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "feed-comment-sticker-content-"
        )).firstMatch
        reveal(sticker, in: app)
        XCTAssertTrue(sticker.isHittable)
        XCTAssertFalse(identified("feed-detail-error", in: app).exists)
        screenshot(app, name: "Comment with restored sticker and caption")
        closeDetail(in: app)
    }

    func testRemovingCommentStickerPreservesTextAndEmojiCanBeInserted() {
        continueAfterFailure = false
        let app = application(light: false)
        launch(app)
        app.buttons["feed-post-open-" + firstPostID].tap()
        let field = identified("feed-comment-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Привет")
        chooseCommentSticker(in: app)
        let remove = app.buttons["feed-comment-sticker-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Привет")
        app.buttons["feed-comment-expressions"].tap()
        let mode = app.segmentedControls["feed-comment-expression-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.buttons["Эмодзи"].tap()
        let emoji = app.buttons["feed-comment-emoji-0"]
        XCTAssertTrue(emoji.waitForExistence(timeout: 5))
        emoji.tap()
        XCTAssertTrue(identified("feed-comment-expression-picker", in: app).waitForNonExistence(timeout: 5))
        assertEventually("The emoji picker inserts actual text into the draft") {
            (field.value as? String)?.contains("😀") == true
        }
        assertEventually("The comment can be sent after the picker closes and its draft finishes saving") {
            let send = app.buttons["feed-comment-send"]
            return send.isEnabled && send.isHittable
        }
        screenshot(app, name: "Comment composer with emoji in dark theme")
        closeDetail(in: app)
    }

    func testVoiceCommentCanBePreviewedRestoredAndPublished() {
        continueAfterFailure = false
        let app = application(light: false)
        launch(app)
        app.buttons["feed-post-open-" + firstPostID].tap()
        let microphone = app.buttons["feed-comment-microphone"]
        assertControl(microphone, in: app)
        microphone.tap()
        allowCommentMicrophoneIfRequested(in: app)
        let stop = app.buttons["feed-comment-record-stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        assertEventually("The microphone must record real audio before previewing it") {
            let elapsed = app.staticTexts["feed-comment-record-elapsed"]
            return stop.isEnabled && elapsed.exists
                && !["0:00 / 2:00", "0:01 / 2:00"].contains(elapsed.label)
        }
        stop.tap()
        let preview = identified("feed-comment-selected-voice", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        let play = preview.buttons["feed-comment-voice-play"]
        assertEventually("The saved voice draft must be available for playback") { play.isEnabled && play.isHittable }
        play.tap()
        assertEventually("Preview must actually enter audio playback") { play.label == "Пауза" }
        play.tap()
        screenshot(app, name: "Glassy comment composer with a recorded voice draft")
        closeDetail(in: app)
        app.terminate(); launch(app)
        app.buttons["feed-post-open-" + firstPostID].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 8), "The same account must restore its saved recording")
        let send = app.buttons["feed-comment-send"]
        assertEventually("Restored voice must be ready for explicit submission") { send.isEnabled && send.isHittable }
        send.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 8))
        let published = identified("feed-detail-content", in: app).descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "feed-comment-voice-"
        )).matching(NSPredicate(format: "identifier != %@ AND identifier != %@", "feed-comment-voice-play", "feed-comment-voice-position")).firstMatch
        reveal(published, in: app)
        XCTAssertTrue(published.buttons["feed-comment-voice-play"].isEnabled)
        XCTAssertFalse(identified("feed-detail-error", in: app).exists)
        screenshot(app, name: "Published local voice comment")
    }

    func testGlassyCommentComposerKeepsTouchTargetsAndCancelsRecordingWithoutLosingText() {
        continueAfterFailure = false
        let app = application()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        launch(app)
        app.buttons["feed-post-open-" + firstPostID].tap()
        let attach = app.buttons["feed-comment-attachments"]
        let expressions = app.buttons["feed-comment-expressions"]
        let mic = app.buttons["feed-comment-microphone"]
        for control in [attach, expressions, mic] { assertControl(control, in: app) }
        let initialControlsBottom = mic.frame.maxY
        let capsule = identified("feed-comment-input-capsule", in: app)
        XCTAssertTrue(capsule.frame.contains(expressions.frame), "Emoji belongs inside the input capsule")
        XCTAssertFalse(attach.frame.intersects(capsule.frame))
        XCTAssertFalse(mic.frame.intersects(capsule.frame))
        let field = identified("feed-comment-field", in: app)
        field.tap(); field.typeText("Текст останется")
        attach.tap()
        let record = app.buttons["feed-comment-record-voice"]
        XCTAssertTrue(record.waitForExistence(timeout: 5)); record.tap()
        allowCommentMicrophoneIfRequested(in: app)
        let cancel = app.buttons["feed-comment-record-cancel"]
        assertControl(cancel, in: app)
        cancel.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let send = app.buttons["feed-comment-send"]
        assertEventually("Cancelling recording must dismiss the keyboard and return the composer to its original bottom edge") {
            let keyboard = app.keyboards.firstMatch
            let keyboardVisible = keyboard.exists && keyboard.frame.intersects(app.windows.firstMatch.frame)
            return !keyboardVisible && send.exists && send.isHittable
                && attach.isHittable && expressions.isHittable
                && abs(send.frame.maxY - initialControlsBottom) <= 3
        }
        for control in [attach, expressions, send] { assertControl(control, in: app) }
        XCTAssertTrue(capsule.frame.contains(expressions.frame))
        XCTAssertFalse(attach.frame.intersects(capsule.frame))
        XCTAssertFalse(send.frame.intersects(capsule.frame))
        XCTAssertEqual(field.value as? String, "Текст останется")
        XCTAssertFalse(identified("feed-comment-selected-voice", in: app).exists)
        XCTAssertFalse(app.buttons["feed-comment-record-stop"].exists)
        screenshot(app, name: "Accessible comment capsule after recording cancellation")
        field.tap()
        let reopenedKeyboard = app.keyboards.firstMatch
        XCTAssertTrue(reopenedKeyboard.waitForExistence(timeout: 5))
        assertEventually("Refocusing after cancellation must restore keyboard avoidance") {
            // iOS exposes predictive suggestions separately from Keyboard.
            // Measure the real top of both native surfaces, not the first key.
            let suggestions = app.otherElements.matching(identifier: "SystemInputAssistantView").firstMatch
            let keyboardTop = suggestions.exists && !suggestions.frame.isEmpty
                ? min(reopenedKeyboard.frame.minY, suggestions.frame.minY)
                : reopenedKeyboard.frame.minY
            return send.frame.maxY <= keyboardTop + 1
                && send.frame.maxY >= keyboardTop - 24
                && app.windows.firstMatch.frame.contains(send.frame)
        }
        XCTAssertEqual(field.value as? String, "Текст останется")
        closeDetail(in: app)
    }

    private func allowCommentMicrophoneIfRequested(in app: XCUIApplication) {
        for owner in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let alert = owner.alerts.firstMatch
            guard alert.waitForExistence(timeout: 1) else { continue }
            let microphone = alert.staticTexts.matching(NSPredicate(
                format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "микрофон", "microphone"
            )).firstMatch
            guard microphone.exists else { continue }
            for label in ["Разрешить", "Allow", "OK", "ОК"] where alert.buttons[label].exists {
                alert.buttons[label].tap(); return
            }
        }
    }

    private func chooseCommentSticker(in app: XCUIApplication) {
        let expressions = app.buttons["feed-comment-expressions"]
        assertControl(expressions, in: app)
        expressions.tap()
        let mode = app.segmentedControls["feed-comment-expression-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.buttons["Стикеры"].tap()
        let sticker = app.buttons["feed-comment-sticker-nexus-hello-v1"]
        XCTAssertTrue(sticker.waitForExistence(timeout: 5))
        sticker.tap()
        XCTAssertTrue(identified("feed-comment-expression-picker", in: app).waitForNonExistence(timeout: 5))
    }

    func testCommentPhotoCanBeInspectedAndRestoredBeforePublishing() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        app.buttons["feed-post-open-" + firstPostID].tap()
        app.buttons["feed-comment-attachments"].tap()
        let picker = app.buttons["feed-comment-photo-picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        // The system Photos picker exposes its iOS 26 grid items as images,
        // rather than collection-view cells. Scope the query to that grid.
        let grid = app.scrollViews["photosView_content_scroll_view"]
        let photos = grid.images.matching(identifier: "PXGGridLayout-Info")
        let window = app.windows.firstMatch
        var photo: XCUIElement?
        assertEventually("The native photo picker must display at least one seeded image inside its viewport") {
            guard grid.exists else { return false }
            let viewport = grid.frame.intersection(window.frame)
            photo = photos.allElementsBoundByIndex.first {
                let frame = $0.frame
                return frame.width >= 44 && frame.height >= 44 && viewport.contains(frame)
            }
            return photo != nil
        }
        guard let photo else { return }
        if photo.isHittable {
            photo.tap()
        } else {
            // iOS 26's remote Photos grid reports {-1, -1} as its AX hit point
            // even for a fully visible image. Use that image's verified frame.
            let frame = photo.frame
            let origin = window.frame.origin
            window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y)).tap()
        }
        let done = app.navigationBars.buttons["Add"]
        assertEventually("Selecting a photo must enable the native picker's confirmation") {
            photo.isSelected && done.exists && done.isEnabled
                && !done.frame.isEmpty && window.frame.contains(done.frame)
        }
        if done.isHittable {
            done.tap()
        } else {
            // The remote picker's confirmation has the same AX hit-point
            // limitation as its grid. Its enabled, visible frame is verified.
            let frame = done.frame
            let origin = window.frame.origin
            window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y)).tap()
        }
        let preview = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "feed-comment-attachment-preview-"
        )).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 12))
        assertEventually("A selected photo must finish importing before leaving the discussion") {
            app.buttons["feed-comment-send"].isEnabled
        }
        preview.tap()
        XCTAssertTrue(identified("feed-photo-viewer", in: app).waitForExistence(timeout: 5))
        screenshot(app, name: "Comment photo fits the full viewer")
        app.buttons["feed-photo-close"].tap()
        closeDetail(in: app)
        app.terminate()
        launch(app)
        app.buttons["feed-post-open-" + firstPostID].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 8), "Selected photos must survive process restart")
        app.buttons["feed-comment-send"].tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 8))
        let published = identified("feed-detail-content", in: app).descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "feed-comment-photos-"
        )).firstMatch
        reveal(published, in: app)
        XCTAssertTrue(published.isHittable)
        XCTAssertFalse(identified("feed-detail-error", in: app).exists)
        screenshot(app, name: "Published photo-only comment")
        closeDetail(in: app)
    }

    func testSavedPostCanBeAddedToCollectionAndFoundInLibrary() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        let like = app.buttons["feed-like-" + firstPostID]
        reveal(like, in: app)
        like.tap()
        assertEventually("A completed like must expose its selected state and remain usable") {
            like.label == "Убрать отметку нравится" && like.isSelected && like.isEnabled
        }
        let save = app.buttons["feed-save-" + firstPostID]
        reveal(save, in: app)
        save.tap()
        assertEventually("Bookmark action must reflect saved state") {
            save.label == "Убрать из сохранённого" && save.isEnabled
        }
        screenshot(app, name: "Red like and blue bookmark after successful mutations")
        let menu = app.buttons["feed-post-menu-" + firstPostID]
        revealEarlierFeedControl(menu, in: app)
        menu.tap()
        let collect = app.buttons["В подборку"]
        XCTAssertTrue(collect.waitForExistence(timeout: 5))
        collect.tap()
        let name = identified("feed-collection-name", in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Идеи для интерфейса")
        let create = app.buttons["feed-collection-create"]
        reveal(create, in: app)
        create.tap()
        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
            "feed-collection-row-", "Идеи для интерфейса"
        )).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        scrollToTop(in: app)
        reveal(row, in: app)
        XCTAssertFalse(row.isSelected)
        row.tap()
        assertEventually("The selected collection must contain this post") { row.isSelected }
        let done = app.buttons["feed-collection-done"]
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        assertEventually("Wait for the collection sheet to finish dismissing") {
            app.buttons["feed-library"].isHittable
        }

        app.buttons["feed-library"].tap()
        let close = app.buttons["feed-library-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let collection = app.buttons["Идеи для интерфейса"]
        XCTAssertTrue(collection.waitForExistence(timeout: 5))
        collection.tap()
        // The library and the feed behind its sheet deliberately reuse cards.
        let library = app.otherElements["feed-library-content"]
        XCTAssertTrue(library.waitForExistence(timeout: 8))
        let savedPost = library.buttons["feed-post-open-" + firstPostID]
        reveal(savedPost, in: app)
        XCTAssertTrue(savedPost.label.contains(firstPostTitle))
        screenshot(app, name: "Feed saved collection")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    func testInterestsRemainSelectedAfterRestart() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        openInterests(in: app)
        let design = app.buttons["feed-interest-design"]
        XCTAssertTrue(design.waitForExistence(timeout: 5))
        XCTAssertFalse(design.isSelected)
        design.tap()
        assertEventually("Selecting an interest must update its selection trait") {
            design.isSelected && design.isEnabled
        }
        let done = app.buttons["Готово"]
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        app.terminate()
        launch(app)
        openInterests(in: app)
        XCTAssertTrue(design.waitForExistence(timeout: 5))
        XCTAssertTrue(design.isSelected)
        screenshot(app, name: "Feed interests restored")
        app.buttons["Готово"].tap()
        XCTAssertTrue(design.waitForNonExistence(timeout: 5))
    }

    func testRemovingLastSavedPostUpdatesTheOpenLibraryImmediately() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        let save = app.buttons["feed-save-" + firstPostID]
        reveal(save, in: app)
        save.tap()
        assertEventually("Saving the fixture must complete before opening the library") {
            save.label == "Убрать из сохранённого" && save.isEnabled
        }
        let openLibrary = app.buttons["feed-library"]
        assertEventually("The library action must be ready") { openLibrary.isHittable }
        openLibrary.tap()
        let close = app.buttons["feed-library-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let library = app.otherElements["feed-library-content"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        let savedPost = library.buttons["feed-post-open-" + firstPostID]
        XCTAssertTrue(savedPost.waitForExistence(timeout: 8))
        let unsave = library.buttons["feed-save-" + firstPostID]
        reveal(unsave, in: app)
        XCTAssertEqual(unsave.label, "Убрать из сохранённого")
        unsave.tap()
        XCTAssertTrue(savedPost.waitForNonExistence(timeout: 8),
                      "The open library must remove an unsaved post without reopening its sheet")
        XCTAssertTrue(identified("feed-library-empty", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(library.staticTexts["Здесь пока пусто"].exists)
        XCTAssertTrue(close.isHittable, "The same library sheet must remain open")
        screenshot(app, name: "Open library updates after removing its last saved post")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    func testFollowingControlsSubscriptionsWithoutMixingUnfollowedAuthors() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        let following = app.buttons["feed-mode-subscriptions"]
        let forYou = app.buttons["feed-mode-forYou"]
        following.tap()
        XCTAssertTrue(app.staticTexts["Здесь будут ваши авторы"].waitForExistence(timeout: 5))
        forYou.tap()
        let menu = app.buttons["feed-post-menu-" + firstPostID]
        reveal(menu, in: app)
        menu.tap()
        let follow = app.buttons["Подписаться на автора"]
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        follow.tap()
        XCTAssertTrue(follow.waitForNonExistence(timeout: 5))
        following.tap()
        let post = app.buttons["feed-post-open-" + firstPostID]
        reveal(post, in: app)
        XCTAssertTrue(post.isHittable)
        XCTAssertFalse(app.buttons["feed-post-open-local-post-002"].exists,
                       "Following Anna must not subscribe to Lev's posts")
        scrollToTop(in: app)
        reveal(menu, in: app)
        menu.tap()
        let unfollow = app.buttons["Отписаться от автора"]
        XCTAssertTrue(unfollow.waitForExistence(timeout: 5))
        unfollow.tap()
        XCTAssertTrue(unfollow.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Здесь будут ваши авторы"].waitForExistence(timeout: 8))
        XCTAssertFalse(post.exists)
    }

    func testCommunityAndAuthorSubscriptionsPersistIndependently() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        openFirstCommunity(in: app)
        let community = app.buttons["feed-community-follow"]
        let author = app.buttons["feed-author-follow"]
        XCTAssertEqual(community.label, "Подписаться на сообщество")
        XCTAssertEqual(author.label, "Подписаться на автора")
        community.tap()
        assertEventually("Community follow must complete without following its author") {
            community.label == "Вы подписаны на сообщество" && community.isEnabled
                && author.label == "Подписаться на автора"
        }
        author.tap()
        assertEventually("Both independent subscriptions must be durably acknowledged") {
            author.label == "Вы подписаны на автора" && author.isEnabled
                && community.label == "Вы подписаны на сообщество"
        }
        app.terminate()
        launch(app)
        openFirstCommunity(in: app)
        XCTAssertEqual(community.label, "Вы подписаны на сообщество")
        XCTAssertEqual(author.label, "Вы подписаны на автора")
        author.tap()
        assertEventually("Unfollowing an author must retain the separate community subscription") {
            author.label == "Подписаться на автора" && author.isEnabled
                && community.label == "Вы подписаны на сообщество"
        }
        let close = app.navigationBars["Сообщество"].buttons["Закрыть"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        app.buttons["feed-mode-subscriptions"].tap()
        // Post 005 is by Lev, while the community was opened through Anna's
        // post 001. It must appear through the community subscription alone.
        // Detached search intentionally searches all posts. Verify this post
        // in the selected subscription feed itself, not in that projection.
        let otherAuthor = app.scrollViews["feed-scroll"].buttons["feed-post-open-local-post-005"]
        reveal(otherAuthor, in: app)
        XCTAssertTrue(otherAuthor.label.contains("Когда пустое место помогает"))
        XCTAssertTrue(app.buttons["feed-mode-subscriptions"].isSelected)
        screenshot(app, name: "Community subscription includes another author")
    }

    func testEditingOwnPostPreservesIdentityAndCommentBeforeConfirmedDeletion() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        let title = "Своя публикация с обсуждением"
        let comment = "Комментарий к исходной публикации"
        let addition = " Добавлена важная подробность."
        publish(title: title, body: "Первоначальный текст.", in: app)
        let post = findPost(title: title, in: app)
        let postID = String(post.identifier.dropFirst("feed-post-open-".count))
        XCTAssertFalse(postID.isEmpty)
        post.tap()
        addComment(comment, in: app)
        closeDetail(in: app)
        scrollToTop(in: app)
        let menu = app.buttons["feed-post-menu-" + postID]
        reveal(menu, in: app)
        menu.tap()
        let edit = app.buttons["feed-edit-" + postID]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Подписаться на автора"].exists,
                       "An own-post menu must not offer a subscription the repository rejects")
        XCTAssertFalse(app.buttons["Отписаться от автора"].exists)
        edit.tap()
        let body = identified("feed-edit-body", in: app)
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, "Первоначальный текст.")
        body.tap()
        body.typeText(addition)
        let editedBody = body.value as? String ?? ""
        XCTAssertTrue(editedBody.contains(addition.trimmingCharacters(in: .whitespaces)))
        let save = app.buttons["feed-edit-save"]
        assertEventually("The valid changed publication must be saveable") { save.isEnabled }
        save.tap()
        XCTAssertTrue(app.buttons["feed-edit-cancel"].waitForNonExistence(timeout: 8))
        let samePost = app.buttons["feed-post-open-" + postID]
        reveal(samePost, in: app)
        XCTAssertTrue(samePost.label.contains(editedBody))
        samePost.tap()
        reveal(app.staticTexts[comment], in: app)
        XCTAssertTrue(app.staticTexts[comment].isHittable,
                      "Editing must preserve the original discussion, rather than republish")
        closeDetail(in: app)
        scrollToTop(in: app)
        reveal(menu, in: app)
        menu.tap()
        let delete = app.buttons["feed-delete-" + postID]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let deletionDialog = app.sheets["Удалить публикацию?"]
        XCTAssertTrue(deletionDialog.waitForExistence(timeout: 5))
        let confirm = deletionDialog.buttons["Удалить публикацию"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        cancelDeletionDialog(deletionDialog, in: app)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(samePost.exists, "Cancelling deletion must keep the existing publication")
        menu.tap()
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(deletionDialog.waitForExistence(timeout: 5))
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(samePost.waitForNonExistence(timeout: 8))
        app.terminate()
        launch(app)
        searchFeed(for: title, in: app)
        XCTAssertTrue(app.staticTexts["Пока ничего не найдено"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["feed-post-open-" + postID].exists)
    }

    func testReadingPositionSurvivesDetailAndTabRoundTrips() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        for _ in 0..<4 { app.swipeUp() }
        let top = app.otherElements["feed-header"].frame.maxY
        let bottom = app.tabBars.firstMatch.frame.minY
        let feed = app.scrollViews["feed-scroll"]
        let visible = feed.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "feed-post-open-"
        )).allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.minY > top + 4 && $0.frame.maxY < bottom - 4
        }
        guard let visible else {
            XCTFail("The scrolled feed must expose a fully visible publication to read")
            return
        }
        // Keep the actual post identity, not an index into a query whose
        // membership changes when LazyVStack and a detail sheet add cards.
        let anchor = feed.buttons[visible.identifier]
        XCTAssertNotEqual(anchor.identifier, "feed-post-open-" + firstPostID)
        assertEventually("The selected publication must be ready before opening its detail") { anchor.isHittable }
        let originalFrame = anchor.frame
        anchor.tap()
        XCTAssertTrue(app.buttons["feed-detail-close"].waitForExistence(timeout: 5))
        closeDetail(in: app)
        assertEventually("Closing a publication must preserve its reading position") {
            anchor.isHittable && abs(anchor.frame.minY - originalFrame.minY) <= 8
        }
        // Native UITabBar does not consistently forward the identifier of its
        // SwiftUI label. Its visible destination label is stable and unique
        // within the tab bar, including after a sheet has been dismissed.
        let chatsTab = app.tabBars.buttons["Чаты"]
        assertEventually("The Chats tab must be interactive after the detail sheet closes") { chatsTab.isHittable }
        chatsTab.tap()
        assertEventually("Tapping Chats must actually select that tab") { chatsTab.isSelected }
        XCTAssertTrue(app.buttons["chat-row-preview-alexandra"].waitForExistence(timeout: 8))
        let feedTab = app.tabBars.buttons["Лента"]
        assertEventually("The Feed tab must be interactive before returning") { feedTab.isHittable }
        feedTab.tap()
        assertEventually("Returning to Feed must select that tab") { feedTab.isSelected }
        assertEventually("Returning from Chats must preserve the same publication and vertical position") {
            anchor.isHittable && abs(anchor.frame.minY - originalFrame.minY) <= 8
        }
        screenshot(app, name: "Feed reading position preserved")
    }

    func testSharingStagesEditableChatDraftWithoutSendingIt() {
        continueAfterFailure = false
        let app = application(localStories: true)
        launch(app)
        let share = app.buttons["feed-share-" + firstPostID]
        reveal(share, in: app)
        share.tap()
        let target = app.buttons["feed-share-chat-preview-alexandra"]
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        target.tap()
        XCTAssertTrue(app.buttons["feed-share-cancel"].waitForNonExistence(timeout: 8))
        let draft = identified("message-composer-field", in: app)
        XCTAssertTrue(draft.waitForExistence(timeout: 10))
        let value = draft.value as? String ?? ""
        XCTAssertTrue(value.contains(firstPostTitle))
        XCTAssertTrue(value.contains("Анна · Nexus"))
        XCTAssertTrue(app.buttons["composer-send-button"].isEnabled)
        assertSharedPostWasNotSent(in: app)

        app.buttons["conversation-back-button"].tap()
        let row = app.buttons["chat-row-preview-alexandra"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertEqual(draft.value as? String, value, "Leaving the chat must preserve the staged draft")
        assertSharedPostWasNotSent(in: app)
        screenshot(app, name: "Feed share remains an unsent draft")
    }

    func testChatStoryMenuRetainsMediaTextAndArchiveDestinations() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        showStories(in: app)
        openStoryAction("story-create-media", in: app)
        let composer = identified("story-composer", in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["story-composer-empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["story-composer-publish"].isEnabled)
        app.buttons["story-composer-cancel"].tap()
        XCTAssertTrue(composer.waitForNonExistence(timeout: 5))

        openStoryAction("story-create-text", in: app)
        XCTAssertTrue(identified("story-composer-text", in: app).waitForExistence(timeout: 5))
        app.buttons["story-composer-cancel"].tap()
        XCTAssertTrue(composer.waitForNonExistence(timeout: 5))
        openStoryAction("story-open-archive", in: app)
        XCTAssertTrue(app.navigationBars["Архив статусов"].waitForExistence(timeout: 5))
        let done = app.buttons["Готово"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["story-own-menu"].isHittable)
        app.buttons["chat-list-stories-toggle"].tap()
        assertEventually("The explicit story toggle must collapse the rail") {
            app.buttons["chat-list-stories-toggle"].value as? String == "Свёрнуто"
        }
        XCTAssertFalse(identified("story-viewer", in: app).exists)
    }

    func testSharingFromDetailDismissesItsSheetBeforePresentingChatPicker() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        let post = app.buttons["feed-post-open-" + firstPostID]
        reveal(post, in: app)
        post.tap()
        let detailClose = app.buttons["feed-detail-close"]
        XCTAssertTrue(detailClose.waitForExistence(timeout: 5))
        let detail = app.otherElements["feed-detail-content"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let expand = detail.buttons["feed-parent-expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        expand.tap()
        let share = detail.buttons["feed-share-" + firstPostID]
        reveal(share, in: app)
        share.tap()
        XCTAssertTrue(detailClose.waitForNonExistence(timeout: 8),
                      "The detail sheet must close before the root share chooser is shown")
        XCTAssertTrue(app.buttons["feed-share-chat-preview-alexandra"].waitForExistence(timeout: 8))
        let cancel = app.buttons["feed-share-cancel"]
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        assertEventually("Cancelling share returns to the usable feed, with no competing modal") {
            app.buttons["feed-compose"].isHittable
        }
        XCTAssertFalse(identified("message-composer-field", in: app).exists)
    }

    func testLocalTextStoryCanBePublishedAndViewedAfterRestart() {
        continueAfterFailure = false
        let app = application(localStories: true)
        launch(app)
        showStories(in: app)
        openStoryAction("story-create-text", in: app)
        let field = identified("story-composer-text", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let text = "Локальная история переживает перезапуск"
        field.tap()
        field.typeText(text)
        let keyboardDone = app.buttons["story-composer-dismiss-keyboard"]
        if keyboardDone.exists { keyboardDone.tap() }
        let publish = app.buttons["story-composer-publish"]
        XCTAssertTrue(publish.isEnabled)
        publish.tap()
        XCTAssertTrue(identified("story-composer", in: app).waitForNonExistence(timeout: 8))
        XCTAssertFalse(identified("story-composer-error", in: app).exists)

        app.terminate()
        launch(app)
        showStories(in: app)
        openStoryAction("story-view-own", in: app)
        XCTAssertTrue(identified("story-viewer", in: app).waitForExistence(timeout: 5))
        let restored = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text)).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        screenshot(app, name: "Local text story restored")
        app.buttons["story-viewer-close"].tap()
        XCTAssertTrue(identified("story-viewer", in: app).waitForNonExistence(timeout: 5))
    }

    func testStrongPullOnlyRevealsStoriesAndUpwardScrollCollapsesThem() {
        continueAfterFailure = false
        let app = application()
        launch(app)
        app.tabBars.buttons["Чаты"].tap()
        let row = app.buttons["chat-row-preview-alexandra"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let toggle = app.buttons["chat-list-stories-toggle"]
        XCTAssertEqual(toggle.value as? String, "Свёрнуто")
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow,
                    thenHoldForDuration: 0.1)
        assertEventually("A deliberate strong pull must settle the story rail open") {
            toggle.value as? String == "Раскрыто"
        }
        XCTAssertTrue(app.buttons["story-own-menu"].isHittable)
        XCTAssertFalse(identified("story-viewer", in: app).exists,
                       "Revealing stories must not automatically start watching one")
        row.swipeUp()
        assertEventually("Scrolling up into conversations must collapse the rail") {
            toggle.value as? String == "Свёрнуто"
        }
        XCTAssertFalse(identified("story-viewer", in: app).exists)
    }

    private func verifyFeedViewport(light: Bool) {
        continueAfterFailure = false
        let app = application(light: light)
        launch(app)
        XCTAssertTrue(app.tabBars.buttons["Лента"].isSelected)
        XCTAssertFalse(app.tabBars.buttons["Статус"].exists)
        XCTAssertTrue(app.buttons["feed-compose"].isEnabled, "The isolated local account can compose publications")
        assertFeedHeader(in: app, english: false)
        let open = app.buttons["feed-post-open-" + firstPostID]
        reveal(open, in: app)
        XCTAssertTrue(open.label.contains(firstPostTitle))
        assertHorizontalContainment(identified("feed-post-" + firstPostID, in: app), in: app)
        for prefix in ["feed-like-", "feed-comments-", "feed-save-", "feed-share-"] {
            let action = app.buttons[prefix + firstPostID]
            reveal(action, in: app)
            assertControl(action, in: app)
            XCTAssertLessThanOrEqual(action.frame.maxY, app.tabBars.firstMatch.frame.minY + 1)
        }
        screenshot(app, name: light ? "Feed light" : "Feed dark")
        openAndCloseEmptyComposer(in: app, english: false)
    }

    private func assertFeedHeader(in app: XCUIApplication, english: Bool, accessibilitySize: Bool = false) {
        let header = app.otherElements["feed-header"]
        let modes = app.otherElements["feed-mode"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertTrue(modes.waitForExistence(timeout: 5))
        let modeIDs = ["feed-mode-forYou", "feed-mode-subscriptions"]
        XCTAssertEqual(modes.buttons.count, 2, "The main header must expose exactly two feed destinations")
        XCTAssertEqual(Set(modes.buttons.allElementsBoundByIndex.map(\.identifier)), Set(modeIDs))
        let forYou = modes.buttons[modeIDs[0]]
        let following = modes.buttons[modeIDs[1]]
        XCTAssertEqual(forYou.label, english ? "For You" : "Для вас")
        XCTAssertEqual(following.label, english ? "Following" : "Подписки")
        XCTAssertTrue(forYou.isSelected)
        XCTAssertFalse(following.isSelected)
        XCTAssertEqual(forYou.frame.width, following.frame.width, accuracy: 2,
                       "Both destinations must have equal, independent touch areas")
        let search = app.buttons["feed-search"]
        let settings = app.buttons["feed-settings"]
        let library = app.buttons["feed-library"]
        let compose = app.buttons["feed-compose"]
        let headerControls = [forYou, following, search, settings, library]
        for control in headerControls {
            assertControl(control, in: app)
            XCTAssertTrue(header.frame.insetBy(dx: -1, dy: -1).contains(control.frame),
                          "Pinned control must fit inside the header: \(control.identifier)")
        }
        assertControl(compose, in: app)
        let controls = headerControls + [compose]
        for (index, control) in controls.enumerated() {
            for other in controls.dropFirst(index + 1) {
                XCTAssertFalse(control.frame.intersects(other.frame),
                               "Touch areas must not overlap: \(control.identifier), \(other.identifier)")
            }
        }
        XCTAssertEqual(app.buttons.matching(identifier: "feed-compose").count, 1,
                       "Publishing has one floating entry point, not a duplicate header action")
        XCTAssertGreaterThanOrEqual(search.frame.minX, modes.frame.maxX - 1)
        if !accessibilitySize {
            XCTAssertEqual(modes.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 2,
                           "The standard two-tab capsule must stay centered independently of search")
        }
        XCTAssertGreaterThan(compose.frame.minY, header.frame.maxY)
        XCTAssertGreaterThan(compose.frame.midY, app.windows.firstMatch.frame.midY)
        XCTAssertLessThanOrEqual(compose.frame.maxY, app.tabBars.firstMatch.frame.minY + 1,
                                "Floating compose must remain above the native tab bar")
        XCTAssertEqual(compose.label, english ? "New post" : "Новая публикация")
        XCTAssertEqual(library.label, english ? "Saved" : "Сохранённое")
        XCTAssertFalse(app.textFields["feed-search"].exists, "Search opens on demand instead of using a permanent query row")
    }

    private func verifyMaximumAccessibilityHeader(light: Bool, english: Bool) {
        continueAfterFailure = false
        let app = application(light: light, english: english)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        launch(app)
        assertFeedHeader(in: app, english: english, accessibilitySize: true)
        let categories = app.buttons["feed-category-menu"]
        reveal(categories, in: app)
        assertControl(categories, in: app)
        XCTAssertEqual(categories.value as? String, english ? "All topics" : "Все темы")
        categories.tap()
        let design = app.buttons[english ? "Design" : "Дизайн"]
        XCTAssertTrue(design.waitForExistence(timeout: 5))
        XCTAssertTrue(design.isHittable)
        design.tap()
        assertEventually("The accessible category menu must select the Design filter") {
            categories.value as? String == (english ? "Design" : "Дизайн") && categories.isHittable
        }
        XCTAssertTrue(app.buttons["feed-post-open-" + firstPostID].waitForExistence(timeout: 8))
        categories.tap()
        let technology = app.buttons[english ? "Technology" : "Технологии"]
        XCTAssertTrue(technology.waitForExistence(timeout: 5))
        XCTAssertTrue(technology.isHittable)
        technology.tap()
        assertEventually("Changing the category must update the actual feed, not only its label") {
            categories.value as? String == (english ? "Technology" : "Технологии")
                && !app.buttons["feed-post-open-" + self.firstPostID].exists
        }
        XCTAssertTrue(app.buttons["feed-post-open-local-post-002"].waitForExistence(timeout: 8))
        assertControl(categories, in: app)
        assertFeedHeader(in: app, english: english, accessibilitySize: true)
        screenshot(app, name: english ? "English dark feed maximum accessibility text" : "Russian light feed maximum accessibility text")

        searchFeed(for: firstPostTitle, in: app)
        XCTAssertTrue(app.buttons["feed-post-open-" + firstPostID].waitForExistence(timeout: 8))
        assertControl(app.buttons["scoped-search-close"], in: app)
        closeFeedSearch(in: app)
        XCTAssertEqual(categories.value as? String, english ? "Technology" : "Технологии",
                       "Temporary search must not overwrite the selected category")
        openAndCloseEmptyComposer(in: app, english: english)
    }

    private func openAndCloseEmptyComposer(in app: XCUIApplication, english: Bool) {
        let compose = app.buttons["feed-compose"]
        assertControl(compose, in: app)
        compose.tap()
        let addTitle = app.buttons["feed-compose-add-title"]
        XCTAssertTrue(addTitle.waitForExistence(timeout: 5))
        XCTAssertEqual(addTitle.label, english ? "Add a title" : "Добавить заголовок")
        addTitle.tap()
        XCTAssertTrue(identified("feed-compose-title", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["feed-compose-publish"].isEnabled,
                       "Opening the floating action must not publish an empty post")
        let close = app.buttons["feed-compose-close"]
        XCTAssertEqual(close.label, english ? "Close" : "Закрыть")
        assertEventually("The empty composer must finish presentation before closing") { close.isEnabled && close.isHittable }
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        assertEventually("Cancelling the editor restores the same floating action") { compose.isHittable }
    }

    private func searchFeed(for query: String, in app: XCUIApplication) {
        let search = app.textFields["feed-scoped-search"]
        if !search.exists {
            let open = app.buttons["feed-search"]
            assertControl(open, in: app)
            open.tap()
        }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        assertEventually("The detached feed search must be ready for editing") { search.isHittable }
        let clear = app.buttons.matching(NSPredicate(
            format: "label IN %@", ["Очистить поиск", "Clear search"]
        )).element
        if clear.exists {
            assertEventually("The existing query must be clearable before replacing it") { clear.isHittable }
            clear.tap()
        }
        search.tap()
        search.typeText(query + "\n")
        XCTAssertEqual(search.value as? String, query, "A new search must replace, not append to, the earlier query")
    }

    private func closeFeedSearch(in app: XCUIApplication) {
        let close = app.buttons["scoped-search-close"]
        assertControl(close, in: app)
        close.tap()
        XCTAssertTrue(app.textFields["feed-scoped-search"].waitForNonExistence(timeout: 5))
        assertEventually("Closing detached search restores the pinned feed header") {
            app.buttons["feed-search"].isHittable && app.buttons["feed-compose"].isHittable
        }
    }

    private func application(light: Bool = true, localStories: Bool = false, english: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--nexus-ui-preview", "--nexus-ui-auth-signed-out",
                               "--nexus-ui-preview-feed", "-AppleLanguages", english ? "(en)" : "(ru)",
                               "-AppleLocale", english ? "en_US" : "ru_RU"]
        if english { app.launchArguments.append("--nexus-ui-auth-language-en") }
        if light { app.launchArguments.append("--nexus-ui-preview-light") }
        if localStories { app.launchArguments.append("--nexus-local-lab") }
        app.launchEnvironment["NEXUS_UI_TEST_PREVIEW"] = "1"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_MODE"] = "signed-out"
        app.launchEnvironment["NEXUS_UI_TEST_AUTH_RUN_ID"] = UUID().uuidString
        app.launchEnvironment["NEXUS_LOCAL_NETWORK"] = "online"
        return app
    }

    private func launch(_ app: XCUIApplication) {
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Разрешить", "Allow"] where springboard.buttons[label].waitForExistence(timeout: 1) {
            springboard.buttons[label].tap()
            break
        }
        XCTAssertTrue(app.buttons["feed-compose"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["feed-post-open-" + firstPostID].waitForExistence(timeout: 8))
    }

    private func publish(title: String, body: String, question: Bool = false, in app: XCUIApplication) {
        let compose = app.buttons["feed-compose"]
        assertEventually("The compose action must be enabled and hittable before opening the editor") {
            compose.exists && compose.isEnabled && compose.isHittable
        }
        compose.tap()
        let field = identified("feed-compose-body", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        if question { app.segmentedControls["feed-compose-kind"].buttons["Вопрос"].tap() }
        let titleField = identified("feed-compose-title", in: app)
        if !question {
            let addTitle = app.buttons["feed-compose-add-title"]
            XCTAssertTrue(addTitle.waitForExistence(timeout: 5))
            addTitle.tap()
        }
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText(title)
        field.tap()
        field.typeText(body)
        let publish = app.buttons["feed-compose-publish"]
        assertEventually("Valid publication must become enabled after draft autosave finishes") {
            publish.isEnabled
        }
        publish.tap()
        XCTAssertTrue(app.buttons["feed-compose-close"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["feed-compose"].isHittable)
    }

    private func findPost(title: String, in app: XCUIApplication) -> XCUIElement {
        searchFeed(for: title, in: app)
        let post = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "feed-post-open-", title
        )).firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 8), "The search must return the published post")
        reveal(post, in: app)
        return post
    }

    private func addComment(_ text: String, in app: XCUIApplication) {
        let field = identified("feed-comment-field", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
        app.buttons["feed-comment-send"].tap()
        assertEventually("Successful comment submission must clear only the submitted text") {
            (field.value as? String) != text && app.buttons["feed-comment-microphone"].exists
        }
        let comment = app.staticTexts[text]
        reveal(comment, in: app)
        XCTAssertTrue(comment.isHittable)
    }

    private func closeDetail(in app: XCUIApplication) {
        let close = app.buttons["feed-detail-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    private func cancelDeletionDialog(_ dialog: XCUIElement, in app: XCUIApplication) {
        let cancel = dialog.buttons["Отмена"]
        if cancel.exists {
            cancel.tap()
        } else {
            // iOS 26 presents this confirmation as a popover and intentionally
            // omits its cancel button. Its native outside-dismiss region is
            // the cancellation action; never tap the popover's central button.
            let dismissal = app.otherElements["PopoverDismissRegion"]
            XCTAssertTrue(dismissal.waitForExistence(timeout: 5))
            let outside = dismissal.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
            XCTAssertFalse(dialog.frame.contains(outside.screenPoint))
            outside.tap()
        }
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
    }

    private func openInterests(in app: XCUIApplication) {
        let settings = app.buttons["feed-settings"]
        assertEventually("The settings menu must be hittable before opening it") { settings.isHittable }
        settings.tap()
        let item = app.buttons["feed-menu-interests"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        assertEventually("The interests menu item must be ready before selecting it") { item.isHittable }
        item.tap()
        XCTAssertTrue(app.buttons["feed-interest-design"].waitForExistence(timeout: 5))
    }

    private func openFirstCommunity(in app: XCUIApplication) {
        let author = app.buttons["feed-post-author-" + firstPostID]
        reveal(author, in: app)
        author.tap()
        XCTAssertTrue(app.buttons["feed-community-follow"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["feed-author-follow"].waitForExistence(timeout: 5))
    }

    private func showStories(in app: XCUIApplication) {
        app.tabBars.buttons["Чаты"].tap()
        let toggle = app.buttons["chat-list-stories-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        assertControl(toggle, in: app)
        if toggle.value as? String != "Раскрыто" { toggle.tap() }
        XCTAssertTrue(app.buttons["story-own-menu"].waitForExistence(timeout: 8))
        assertControl(app.buttons["story-own-menu"], in: app)
    }

    private func openStoryAction(_ identifier: String, in app: XCUIApplication) {
        let own = app.buttons["story-own-menu"]
        XCTAssertTrue(own.waitForExistence(timeout: 5))
        own.tap()
        let action = app.buttons[identifier]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
    }

    private func assertSharedPostWasNotSent(in app: XCUIApplication) {
        let firstMessage = app.staticTexts["Привет! Нативная версия Nexus уже ощущается совсем по‑новому."]
        XCTAssertTrue(firstMessage.waitForExistence(timeout: 8), "Wait for the actual conversation timeline")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", firstPostTitle)).firstMatch.exists,
                       "Selecting a share target must not create an outgoing message")
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        if app.buttons["feed-detail-close"].isHittable,
           app.otherElements["feed-detail-content"].exists {
            revealInPostDetail(element, in: app)
            return
        }
        if !element.exists { _ = element.waitForExistence(timeout: 2) }
        for _ in 0..<6 {
            if element.exists && element.isHittable {
                let bottom = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY
                    : (app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : app.windows.firstMatch.frame.maxY)
                if element.frame.maxY <= bottom + 1 { return }
            }
            app.swipeUp()
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertTrue(element.isHittable, "Expected control must be reachable by scrolling: \(element.identifier)")
    }

    private func revealInPostDetail(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews.containing(.other, identifier: "feed-detail-content").element
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        if !element.exists { _ = element.waitForExistence(timeout: 2) }
        for _ in 0..<6 {
            let frame = scroll.frame.intersection(app.windows.firstMatch.frame)
            let top = max(frame.minY, app.buttons["feed-detail-close"].frame.maxY + 12)
            var bottom = frame.maxY
            for identifier in ["feed-comment-composer", "feed-comment-field"] {
                let composer = identified(identifier, in: app)
                if composer.exists { bottom = min(bottom, composer.frame.minY - 20) }
            }
            if app.keyboards.firstMatch.exists {
                bottom = min(bottom, app.keyboards.firstMatch.frame.minY - 20)
            }
            if element.exists && element.isHittable,
               element.frame.minY >= top, element.frame.maxY <= bottom { return }
            guard bottom - top > 80 else {
                XCTFail("The publication must retain enough visible scroll content above its composer")
                return
            }
            // Application.swipeUp starts at y=537 on this fixture, inside the
            // keyboard-adjacent composer. Only its sibling ScrollView can
            // reveal the submitted comment; never swipe through input controls.
            let upperY = top + (bottom - top) * 0.2
            let lowerY = top + (bottom - top) * 0.8
            let scrollDown = element.exists && element.frame.minY < top
            let origin = scroll.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: frame.midX - scroll.frame.minX,
                                                   dy: (scrollDown ? upperY : lowerY) - scroll.frame.minY))
            let end = origin.withOffset(CGVector(dx: frame.midX - scroll.frame.minX,
                                                 dy: (scrollDown ? lowerY : upperY) - scroll.frame.minY))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertTrue(element.isHittable, "Expected control must be reachable in the publication: \(element.identifier)")
    }

    private func revealEarlierFeedControl(_ element: XCUIElement, in app: XCUIApplication) {
        let feed = app.scrollViews["feed-scroll"]
        XCTAssertTrue(feed.waitForExistence(timeout: 5))
        for _ in 0..<6 {
            let frame = feed.frame.intersection(app.windows.firstMatch.frame)
            let top = max(frame.minY, app.otherElements["feed-header"].frame.maxY + 12)
            let bottom = min(frame.maxY, app.tabBars.firstMatch.frame.minY - 12)
            // The first post menu can already be visible after reacting. Do
            // not rubber-band the whole application three times regardless.
            if element.exists && element.isHittable,
               element.frame.minY >= top, element.frame.maxY <= bottom { return }
            guard bottom - top > 80 else {
                XCTFail("The feed must retain visible content between its header and tab bar")
                return
            }
            // This target precedes the footer we just used. Move toward it,
            // never farther down the catalogue when a lazy row is unmounted.
            let origin = feed.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: frame.midX - feed.frame.minX,
                                                   dy: top + (bottom - top) * 0.2 - feed.frame.minY))
            let end = origin.withOffset(CGVector(dx: frame.midX - feed.frame.minX,
                                                 dy: top + (bottom - top) * 0.8 - feed.frame.minY))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertTrue(element.isHittable, "The earlier publication menu must remain reachable")
        XCTAssertGreaterThanOrEqual(element.frame.minY, app.otherElements["feed-header"].frame.maxY + 1)
        XCTAssertLessThanOrEqual(element.frame.maxY, app.tabBars.firstMatch.frame.minY - 1)
    }

    private func scrollToTop(in app: XCUIApplication) {
        for _ in 0..<3 { app.swipeDown() }
    }

    private func identified(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func assertControl(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertTrue(element.isHittable)
        XCTAssertGreaterThanOrEqual(element.frame.width, 44)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44)
        XCTAssertTrue(app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1).contains(element.frame))
    }

    private func assertHorizontalContainment(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(element.frame.minX, window.minX - 1)
        XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX + 1)
    }

    private func assertEventually(_ message: String, condition: @escaping () -> Bool) {
        if condition() { return }
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        let result = XCTWaiter.wait(for: [expectation], timeout: 8)
        if result != .completed {
            let app = XCUIApplication()
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Readiness failure: " + message
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            screenshot(app, name: "Readiness failure")
        }
        XCTAssertEqual(result, .completed, message)
    }

    private func screenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
