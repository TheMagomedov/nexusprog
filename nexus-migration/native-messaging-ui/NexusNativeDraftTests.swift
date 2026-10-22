import XCTest
import UIKit

@MainActor
final class NexusNativeDraftTests: XCTestCase {
    private let marker = "Проверка Rust 🙂\nЧерновик остаётся на месте"
    private let replacement = "Новый черновик Rust 👩🏽‍💻\nСохраняем 1/1 — café e\u{0301}"
    private enum QualificationError: Error { case wrongDevice, seedNotAuthorized, existingDraft }
    private func openDraft() throws -> (XCUIApplication, XCUIElement) {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let approvedID = env["NEXUS_QA_DEVICE_ID"], UUID(uuidString: approvedID) != nil,
              approvedID == env["SIMULATOR_UDID"],
              let approvedName = env["NEXUS_QA_DEVICE_NAME"], approvedName.contains("QA"),
              approvedName == env["SIMULATOR_DEVICE_NAME"] else { throw QualificationError.wrongDevice }
        let app = XCUIApplication(bundleIdentifier: "com.nexuscorp.chat.telegram-preview")
        app.launchEnvironment.removeValue(forKey: "NEXUS_MESSAGING_EXPORT_ID")
        if env["NEXUS_QA_PAUSE_JOURNAL"] == "1" {
            app.launchEnvironment["NEXUS_DRAFT_JOURNAL_PAUSE"] = "1"
        } else {
            app.launchEnvironment.removeValue(forKey: "NEXUS_DRAFT_JOURNAL_PAUSE")
        }
        if env["NEXUS_QA_PROBE_AUTHORITY"] == "1" {
            app.launchEnvironment["NEXUS_DRAFT_AUTHORITY_PROBE"] = "1"
        }
        if let failure = env["NEXUS_QA_FAIL_AUTHORITY"], ["before_apply", "after_apply"].contains(failure) {
            app.launchEnvironment["NEXUS_DRAFT_AUTHORITY_FAIL_ONCE"] = failure
        }
        app.launch()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Анна · Демо")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 45))
        row.tap()
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 15))
        return (app, input)
    }
    private func back(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.4)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.4)))
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
    }
    private func menu(_ app: XCUIApplication, labels: [String]) -> XCUIElement {
        let predicate = NSPredicate(format: "label IN %@", labels)
        let item = app.menuItems.matching(predicate).firstMatch
        if item.waitForExistence(timeout: 2) { return item }
        let button = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 3), "Expected native editing menu action")
        return button
    }
    private func replace(_ app: XCUIApplication, input: XCUIElement, expected: String, with text: String) throws {
        guard ProcessInfo.processInfo.environment["NEXUS_QA_ALLOW_SEED"] == "1" else { throw QualificationError.seedNotAuthorized }
        guard (input.value as? String)?.data(using: .utf8) == expected.data(using: .utf8) else { throw QualificationError.existingDraft }
        input.tap()
        if !expected.isEmpty {
            input.press(forDuration: 1.2)
            menu(app, labels: ["Select All", "Выбрать всё", "Выбрать все"]).tap()
            input.typeText(XCUIKeyboardKey.delete.rawValue)
            XCTAssertEqual(input.value as? String, "")
        }
        if !text.isEmpty {
            UIPasteboard.general.string = text
            input.press(forDuration: 1.2)
            menu(app, labels: ["Paste", "Вставить"]).tap()
            let allow = app.buttons.matching(NSPredicate(format: "label IN %@", ["Allow Paste", "Разрешить вставку"])).firstMatch
            if allow.waitForExistence(timeout: 2) { allow.tap() }
        }
        let match = expectation(for: NSPredicate(format: "value == %@", text), evaluatedWith: input)
        wait(for: [match], timeout: 10)
        back(app)
        app.terminate()
        let (reopened, persisted) = try openDraft()
        XCTAssertEqual((persisted.value as? String)?.data(using: .utf8), text.data(using: .utf8), "Exact draft bytes must survive restart, including combining marks")
        back(reopened)
    }
    func testReplaceSyntheticDraftAndRestart() throws {
        let (app, input) = try openDraft()
        defer { app.terminate() }
        try replace(app, input: input, expected: marker, with: replacement)
    }
    func testClearSyntheticDraftAndRestart() throws {
        let (app, input) = try openDraft()
        defer { app.terminate() }
        try replace(app, input: input, expected: replacement, with: "")
    }
    func testRestoreSyntheticDraftAndRestart() throws {
        let (app, input) = try openDraft()
        defer { app.terminate() }
        try replace(app, input: input, expected: "", with: marker)
    }
    func testSeedNativeUnsentDraft() throws {
        guard ProcessInfo.processInfo.environment["NEXUS_QA_ALLOW_SEED"] == "1" else { throw QualificationError.seedNotAuthorized }
        let (app, input) = try openDraft()
        defer { app.terminate() }
        let prior = input.value as? String ?? ""
        guard prior.isEmpty else { throw QualificationError.existingDraft }
        do {
            // Paste atomically: never press Return, which can send in this client.
            // The disposable QA clipboard receives only this synthetic marker.
            // Do not read a previous clipboard across app privacy boundaries.
            UIPasteboard.general.string = marker
            input.tap()
            input.press(forDuration: 1.2)
            let paste = app.menuItems.matching(NSPredicate(format: "label IN %@", ["Paste", "Вставить"])).firstMatch
            let pasteButton = app.buttons.matching(NSPredicate(format: "label IN %@", ["Paste", "Вставить"])).firstMatch
            if paste.waitForExistence(timeout: 3) { paste.tap() }
            else { XCTAssertTrue(pasteButton.waitForExistence(timeout: 3)); pasteButton.tap() }
            let allow = app.buttons.matching(NSPredicate(format: "label IN %@", ["Allow Paste", "Разрешить вставку"])).firstMatch
            if allow.waitForExistence(timeout: 2) { allow.tap() }
            let match = expectation(for: NSPredicate(format: "value == %@", marker), evaluatedWith: input)
            wait(for: [match], timeout: 10)
        }
        XCTAssertEqual(input.value as? String, marker)
        let image = XCTAttachment(screenshot: input.screenshot()); image.name = "Synthetic native unsent Unicode draft"; image.lifetime = .keepAlways; add(image)
        back(app)
        app.terminate()
        let (reopened, persisted) = try openDraft()
        XCTAssertEqual(persisted.value as? String, marker, "Native draft must survive ordinary restart")
        back(reopened)
    }
    func testVerifySeededNativeDraftAfterExport() throws {
        let (app, input) = try openDraft()
        defer { app.terminate() }
        XCTAssertEqual(input.value as? String, marker, "The ordinary editor retains the exact unsent draft after export")
        let image = XCTAttachment(screenshot: input.screenshot()); image.name = "Native draft after export and ordinary restart"; image.lifetime = .keepAlways; add(image)
        let screen = XCTAttachment(screenshot: app.screenshot()); screen.name = "Unchanged chat with persisted draft"; screen.lifetime = .keepAlways; add(screen)
        back(app)
    }
}
