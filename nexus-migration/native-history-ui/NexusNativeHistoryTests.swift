import XCTest
import UIKit
import Vision

@MainActor
final class NexusNativeHistoryTests: XCTestCase {
    private let marker = "Nexus history QA 👩🏽‍💻 café e\u{0301}"
    private enum Refused: Error { case wrongFixture, existingDraft, existingMessage, missingAction }

    private func openChat() throws -> XCUIApplication {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard env["NEXUS_QA_DEVICE_ID"] == env["SIMULATOR_UDID"],
              let name = env["NEXUS_QA_DEVICE_NAME"], name == env["SIMULATOR_DEVICE_NAME"],
              name.contains("Nexus"), name.contains("QA"),
              env["NEXUS_QA_HISTORY_AUTHORIZED"] == "1" else { throw Refused.wrongFixture }
        let app = XCUIApplication(bundleIdentifier: "com.nexuscorp.chat.telegram-preview")
        if let point = env["NEXUS_QA_HISTORY_FAIL"], !point.isEmpty {
            app.launchEnvironment["NEXUS_HISTORY_FAIL_ONCE"] = point
            app.launchEnvironment["NEXUS_HISTORY_AUTHORITY_FAIL_ONCE"] = point
        }
        if env["NEXUS_QA_HISTORY_PROBE"] == "1" {
            app.launchEnvironment["NEXUS_HISTORY_AUTHORITY_PROBE"] = "1"
        }
        if env["NEXUS_QA_HOLD_NATIVE_DISPATCH"] == "1" {
            app.launchEnvironment["NEXUS_OUTBOX_QA_HOLD_NATIVE_DISPATCH"] = "1"
        }
        if env["NEXUS_QA_HOLD_AFTER_ADMISSION"] == "1" {
            app.launchEnvironment["NEXUS_OUTBOX_DISPATCH_QA_HOLD_AFTER_ADMISSION"] = "1"
        }
        if let point = env["NEXUS_QA_OUTBOX_FAIL"], !point.isEmpty {
            app.launchEnvironment["NEXUS_OUTBOX_AUTHORITY_FAIL_ONCE"] = point
        }
        app.launch()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Команда Nexus · Демо")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 45))
        row.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 15))
        return app
    }
    private func message(_ app: XCUIApplication) -> XCUIElement {
        // Native bubbles expose the author as their label and message content
        // as their value; the accessibility summary may truncate after emoji.
        app.descendants(matching: .any).matching(NSPredicate(format:
            "label IN %@ AND value BEGINSWITH %@", ["Your message", "Ваше сообщение"], "Nexus history QA ")).firstMatch
    }
    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func button(_ app: XCUIApplication, labels: [String]) throws -> XCUIElement {
        let predicate = NSPredicate(format: "label IN %@", labels)
        let buttons = app.buttons.matching(predicate)
        let match = expectation(for: NSPredicate { _, _ in buttons.allElementsBoundByIndex.contains(where: \.isHittable) }, evaluatedWith: app)
        wait(for: [match], timeout: 8)
        let visible = buttons.allElementsBoundByIndex.filter(\.isHittable)
        guard visible.count == 1, let button = visible.first else { throw Refused.missingAction }
        return button
    }
    private func tapSyntheticContextDelete(_ app: XCUIApplication, labels: [String] = ["Delete", "Удалить"]) throws {
        // The retained context menu does not expose its action rows to AX.
        // Locate the visible label in this exact screenshot, never fixed screen
        // coordinates, and require our selected synthetic message in the menu.
        guard app.buttons["Dismiss Context Menu"].waitForExistence(timeout: 3),
              let image = app.screenshot().image.cgImage else { throw Refused.missingAction }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US", "ru-RU"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let observations = request.results ?? []
        guard observations.contains(where: { $0.topCandidates(1).first?.string.hasPrefix("Nexus history QA") == true }) else {
            throw Refused.missingAction
        }
        let matches = observations.filter { labels.contains($0.topCandidates(1).first?.string ?? "") }
        guard matches.count == 1, let target = matches.first else { throw Refused.missingAction }
        app.coordinate(withNormalizedOffset: CGVector(dx: target.boundingBox.midX, dy: 1 - target.boundingBox.midY)).tap()
    }
    func testBaselineChatLayout() throws {
        let app = try openChat(); defer { app.terminate() }
        XCTAssertFalse(message(app).exists)
        screenshot(app, "Baseline group layout")
    }
    func testEnqueueLocalMessageAndRestart() throws {
        let app = try openChat()
        defer { app.terminate() }
        let input = app.textViews.firstMatch
        guard (input.value as? String ?? "").isEmpty else { throw Refused.existingDraft }
        guard !message(app).exists else { throw Refused.existingMessage }
        screenshot(app, "History before local enqueue")
        UIPasteboard.general.string = marker
        input.tap(); input.press(forDuration: 1.2)
        let paste = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Paste", "Вставить"])).firstMatch
        if paste.waitForExistence(timeout: 2) { paste.tap() }
        else { try button(app, labels: ["Paste", "Вставить"]).tap() }
        let allow = app.buttons.matching(NSPredicate(format: "label IN %@", ["Allow Paste", "Разрешить вставку"])).firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let text = expectation(for: NSPredicate(format: "value == %@", marker), evaluatedWith: input)
        wait(for: [text], timeout: 8)
        // The approved simulator has only a copied offline preview account.
        // This explicit tap exercises the real enqueue path; never press Return.
        try button(app, labels: ["Send", "Отправить"]).tap()
        let cleared = expectation(for: NSPredicate(format: "value == %@", ""), evaluatedWith: input)
        wait(for: [cleared], timeout: 10)
        XCTAssertTrue(message(app).waitForExistence(timeout: 10))
        screenshot(app, "Locally queued message, unchanged chat layout")
        app.terminate()
        let reopened = try openChat()
        XCTAssertTrue(message(reopened).waitForExistence(timeout: 10))
        XCTAssertEqual(reopened.textViews.firstMatch.value as? String, "")
        screenshot(reopened, "Queued history survives process restart")
    }
    func testVerifyQueuedLocalMessage() throws {
        let app = try openChat(); defer { app.terminate() }
        XCTAssertTrue(message(app).waitForExistence(timeout: 10))
        XCTAssertEqual(app.textViews.firstMatch.value as? String, "")
        screenshot(app, "Preserved synthetic queued message")
    }
    func testDeleteOnlySyntheticLocalMessageAndRestart() throws {
        let app = try openChat(); defer { app.terminate() }
        let item = message(app)
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.press(forDuration: 1.2)
        screenshot(app, "Synthetic message context menu")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "Synthetic message context accessibility"; tree.lifetime = .keepAlways; add(tree)
        // A pending bubble exposes Cancel Sending; failed/offline history
        // exposes Delete. Follow the real action for the explicit QA mode.
        if ProcessInfo.processInfo.environment["NEXUS_QA_HOLD_NATIVE_DISPATCH"] == "1"
            || ProcessInfo.processInfo.environment["NEXUS_QA_HOLD_AFTER_ADMISSION"] == "1" {
            try tapSyntheticContextDelete(app, labels: ["Cancel Sending", "Отменить отправку"])
        } else {
            try tapSyntheticContextDelete(app)
        }
        // No global history clear or multi-selection is used.
        if !app.buttons["Dismiss Context Menu"].waitForNonExistence(timeout: 2) {
            screenshot(app, "Synthetic message delete confirmation")
            try tapSyntheticContextDelete(app, labels: ["Delete for Me", "Delete for me", "Удалить у меня", "Delete Message", "Delete 1 Message"])
        }
        XCTAssertTrue(app.buttons["Dismiss Context Menu"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 5))
        let removed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: message(app))
        wait(for: [removed], timeout: 10)
        // Local deletion first exposes an Undo grace period. Keep the app alive
        // and the bubble absent through that period before testing a restart.
        let staysRemoved = expectation(for: NSPredicate(format: "exists == true"), evaluatedWith: message(app))
        staysRemoved.isInverted = true
        wait(for: [staysRemoved], timeout: 8)
        app.terminate()
        let reopened = try openChat()
        XCTAssertFalse(message(reopened).exists)
        XCTAssertEqual(reopened.textViews.firstMatch.value as? String, "")
        screenshot(reopened, "Only synthetic history entry removed")
    }
}
