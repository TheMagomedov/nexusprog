import XCTest
import UIKit

private final class NexusQAFailureLatch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func record() { lock.lock(); value = true; lock.unlock() }
    func failed() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// These tests run only on an explicitly copied offline QA account. A host
/// verifier checks committed Rust rows before any crash/restart checkpoint.
@MainActor
final class NexusNativeProducerTests: XCTestCase {
    private enum Refused: Error { case fixture, existingDraft, action, coordinator, recordedFailure }
    private let failureLatch = NexusQAFailureLatch()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var markerA: String { env["NEXUS_QA_MARKER_A"]! }
    private var markerB: String { env["NEXUS_QA_MARKER_B"]! }
    private var markerMedia: String { env["NEXUS_QA_MARKER_MEDIA"]! }
    private var markerAdmit: String { env["NEXUS_QA_MARKER_ADMIT"]! }
    private var markerCommit: String { env["NEXUS_QA_MARKER_COMMIT"]! }
    private var markerUnchanged: String { env["NEXUS_QA_MARKER_UNCHANGED"]! }
    private var markers: [String] { [markerA, markerB, markerMedia, markerAdmit, markerCommit, markerUnchanged] }

    nonisolated override func record(_ issue: XCTIssue) {
        failureLatch.record()
        super.record(issue)
    }

    private func requireNoRecordedFailure() throws {
        // XCTest can resume an async test after an event-synthesis failure even
        // with continueAfterFailure=false. Never perform a later edit/send then.
        if failureLatch.failed() || Task.isCancelled { throw Refused.recordedFailure }
    }

    private func openChat(hold: String? = nil) throws -> XCUIApplication {
        try requireNoRecordedFailure()
        continueAfterFailure = false
        guard env["NEXUS_QA_DEVICE_ID"] == env["SIMULATOR_UDID"],
              let name = env["NEXUS_QA_DEVICE_NAME"], name == env["SIMULATOR_DEVICE_NAME"],
              name.contains("Nexus"), name.contains("QA"), env["NEXUS_QA_PRODUCER_AUTHORIZED"] == "1",
              markers.allSatisfy({ $0.hasPrefix("Nexus producer QA ") }) else { throw Refused.fixture }
        let app = XCUIApplication(bundleIdentifier: "com.nexuscorp.chat.telegram-preview")
        app.launchEnvironment["NEXUS_OUTBOX_QA_HOLD_NATIVE_DISPATCH"] = "1"
        if let hold { app.launchEnvironment["NEXUS_PRODUCER_QA_HOLD_" + hold] = "1" }
        app.launch()
        try requireNoRecordedFailure()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Команда Nexus · Демо")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 45))
        try requireNoRecordedFailure()
        guard XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.count == 0,
              app.alerts.count == 0, row.isHittable else { throw Refused.fixture }
        row.tap()
        try requireNoRecordedFailure()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 15))
        try requireNoRecordedFailure()
        try expectTargetHeader(app)
        return app
    }

    private func expectTargetHeader(_ app: XCUIApplication) throws {
        try requireNoRecordedFailure()
        // The header is observed at y=56..116 in this owned iPhone fixture.
        // A list row or message author with the same label is not a chat header.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        guard springboard.alerts.count == 0, app.alerts.count == 0 else { throw Refused.action }
        let candidates = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Команда Nexus · Демо"))
        let headers = candidates.allElementsBoundByIndex.filter {
            let f = $0.frame
            return $0.isHittable && f.minY >= 40 && f.maxY <= 130
                && f.midX > app.frame.width * 0.35 && f.midX < app.frame.width * 0.65
                && (($0.value as? String) ?? "").isEmpty
        }
        guard headers.count == 1 else {
            screenshot(app, "Target group header refused before composer action")
            throw Refused.fixture
        }
    }

    private func button(_ app: XCUIApplication, labels: [String]) throws -> XCUIElement {
        try requireNoRecordedFailure()
        let buttons = app.buttons.matching(NSPredicate(format: "label IN %@", labels))
        let deadline = Date().addingTimeInterval(10)
        repeat {
            let visible = buttons.allElementsBoundByIndex.filter(\.isHittable)
            if visible.count == 1, let match = visible.first { return match }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        throw Refused.action
    }

    private func replace(_ app: XCUIApplication, expected: String, with text: String) throws {
        try requireNoRecordedFailure()
        try expectTargetHeader(app)
        let input = app.textViews.firstMatch
        // Never replace an arbitrary copied user draft, even if the UI has moved.
        guard (input.value as? String)?.data(using: .utf8) == expected.data(using: .utf8),
              expected.isEmpty || markers.contains(expected),
              text.isEmpty || markers.contains(text) else { throw Refused.existingDraft }
        input.tap()
        try requireNoRecordedFailure()
        if !expected.isEmpty {
            // A long press can leave a multiline editor with a selection but
            // no edit menu. Use the real hardware-keyboard Select All action;
            // the exact-value precondition above and empty-value assertion
            // below still fence every replacement to our synthetic marker.
            input.typeKey("a", modifierFlags: .command)
            try requireNoRecordedFailure()
            input.typeText(XCUIKeyboardKey.delete.rawValue)
            try requireNoRecordedFailure()
            XCTAssertEqual(input.value as? String, "")
            try requireNoRecordedFailure()
        }
        if !text.isEmpty {
            // Ordinary text replacement exercises typing. Image coverage below
            // still exercises real Paste, independently of edit-menu flakiness.
            // Never synthesize Return: this client may treat it as Send.
            guard text.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 }) else { throw Refused.existingDraft }
            input.typeText(text)
            try requireNoRecordedFailure()
        }
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        let deadline = Date().addingTimeInterval(8)
        while input.value as? String != text && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual((input.value as? String)?.data(using: .utf8), text.data(using: .utf8))
        try requireNoRecordedFailure()
    }

    private func checkpoint(_ stage: String) async throws {
        try requireNoRecordedFailure()
        guard let base = env["NEXUS_QA_COORDINATOR"], base.hasPrefix("http://127.0.0.1:"),
              let token = env["NEXUS_QA_COORDINATOR_TOKEN"],
              let url = URL(string: base + "/" + stage) else { throw Refused.coordinator }
        let deadline = Date().addingTimeInterval(45)
        repeat {
            try requireNoRecordedFailure()
            var request = URLRequest(url: url)
            request.setValue(token, forHTTPHeaderField: "X-Nexus-QA-Token")
            request.timeoutInterval = 5
            let (data, response) = try await URLSession.shared.data(for: request)
            try requireNoRecordedFailure()
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Refused.coordinator }
            if value["ready"] as? Bool == true { return }
            if let error = value["fatal"] as? String { XCTFail("Durable checkpoint refused: " + error); throw Refused.coordinator }
            try await Task.sleep(nanoseconds: 150_000_000)
        } while Date() < deadline
        XCTFail("Durable Rust checkpoint did not become ready: " + stage)
        throw Refused.coordinator
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    private func expectInput(_ app: XCUIApplication, _ text: String) throws {
        try requireNoRecordedFailure()
        let input = app.textViews.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        let deadline = Date().addingTimeInterval(10)
        while (input.value as? String)?.data(using: .utf8) != text.data(using: .utf8) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual((input.value as? String)?.data(using: .utf8), text.data(using: .utf8))
        try requireNoRecordedFailure()
    }

    private func expectSingleImagePreview(_ app: XCUIApplication) throws {
        try requireNoRecordedFailure()
        // These are observed elements of the copied English-language fixture's
        // attachment sheet. The ordinary chat composer cannot satisfy this gate.
        let preview = app.descendants(matching: .any).matching(NSPredicate(format: "value BEGINSWITH %@", "Message Preview")).firstMatch
        let caption = app.buttons.matching(NSPredicate(format: "value == %@", markerMedia)).firstMatch
        let deadline = Date().addingTimeInterval(10)
        repeat {
            try requireNoRecordedFailure()
            if preview.exists && caption.exists && caption.isHittable {
                let width = app.frame.width
                let thumbnails = app.images.allElementsBoundByIndex.filter {
                    let size = $0.frame.size
                    return size.width > width * 0.2 && size.width < width * 0.5
                        && abs(size.width - size.height) < 2
                }
                if thumbnails.count == 1 { return }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        screenshot(app, "Image preview gate refused; no Send performed")
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Image preview gate AX"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        XCTFail("Expected real image preview, exactly one thumbnail and the visible exact synthetic caption before Send")
        throw Refused.action
    }

    func testPreparedSendRetainsNewerABAEditor() async throws {
        let app = try openChat(hold: "AFTER_PREPARE"); defer { app.terminate() }
        try replace(app, expected: "", with: markerA)
        try await checkpoint("draft-a")
        try button(app, labels: ["Send", "Отправить"]).tap()
        try await checkpoint("prepared-a")
        XCTAssertEqual(app.textViews.firstMatch.value as? String, markerA)
        // The same unconsumed editor action must reuse its operation identity.
        try button(app, labels: ["Send", "Отправить"]).tap()
        try await checkpoint("duplicate-a")
        try replace(app, expected: markerA, with: markerB)
        try await checkpoint("draft-b")
        try replace(app, expected: markerB, with: markerA)
        try await checkpoint("draft-a-again")
        screenshot(app, "Unsent newer A survives held original send")
        // The host has witnessed the exact third generation in committed NXC.
    }

    func testPreparedSendRecoveryPreservesNewerDraft() async throws {
        let app = try openChat(); defer { app.terminate() }
        try await checkpoint("recovered-a")
        try expectInput(app, markerA)
        screenshot(app, "Prepared old A replays without clearing newer A")
        app.terminate()
        let reopened = try openChat(); defer { reopened.terminate() }
        try await checkpoint("recovered-a-twice")
        try expectInput(reopened, markerA)
        screenshot(reopened, "Repeated replay keeps one stable local message")
    }

    func testCurrentSendConsumesOnlyItsOwnDraft() async throws {
        let app = try openChat(); defer { app.terminate() }
        try expectInput(app, markerA)
        try await checkpoint("own-draft")
        try button(app, labels: ["Send", "Отправить"]).tap()
        try await checkpoint("own-ack")
        try expectInput(app, "")
        screenshot(app, "Current generation cleared after committed receipt")
        app.terminate()
        let reopened = try openChat(); defer { reopened.terminate() }
        try await checkpoint("own-restarted")
        try expectInput(reopened, "")
    }

    func testPastedImageHasDurableOwnedAttachment() async throws {
        let app = try openChat(); defer { app.terminate() }
        try replace(app, expected: "", with: markerMedia)
        try await checkpoint("media-draft")
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 320))
        let image = renderer.image { context in
            UIColor(red: 0.12, green: 0.23, blue: 0.54, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 480, height: 320))
            ("NEXUS\nSynthetic QA image" as NSString).draw(in: CGRect(x: 32, y: 90, width: 420, height: 160),
                withAttributes: [.font: UIFont.systemFont(ofSize: 30, weight: .bold), .foregroundColor: UIColor.white])
        }
        UIPasteboard.general.image = image
        XCTAssertTrue(UIPasteboard.general.hasImages)
        XCTAssertFalse(UIPasteboard.general.hasStrings)
        try requireNoRecordedFailure()
        try expectInput(app, markerMedia)
        try expectTargetHeader(app)
        // Use the normal paste responder action via the hardware keyboard.
        // Keep the existing end-caret: another tap can hit an underlined word
        // and open a spelling menu instead. No app internals or store writes.
        app.textViews.firstMatch.typeKey("v", modifierFlags: .command)
        try requireNoRecordedFailure()
        let allow = app.buttons.matching(NSPredicate(format: "label IN %@", ["Allow Paste", "Разрешить вставку"])).firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        try requireNoRecordedFailure()
        try expectSingleImagePreview(app)
        screenshot(app, "Synthetic image attachment preview")
        try button(app, labels: ["Send", "Отправить", "Send Photo", "Отправить фото"]).tap()
        try await checkpoint("media-ack")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
        try expectInput(app, "")
        screenshot(app, "Image and caption after durable local enqueue")
        app.terminate()
        let reopened = try openChat(); defer { reopened.terminate() }
        try await checkpoint("media-restarted")
        try expectInput(reopened, "")
        screenshot(reopened, "Attachment survives process restart")
    }

    private func expectGalleryImage(_ app: XCUIApplication, selected: Bool) throws {
        try requireNoRecordedFailure()
        guard app.frame.size == CGSize(width: 402, height: 874),
              app.staticTexts["Команда Nexus · Демо"].isHittable else { throw Refused.fixture }
        try expectInput(app, markerMedia)
        if selected {
            let counts = app.staticTexts.matching(NSPredicate(format: "label == %@", "1"))
            XCTAssertTrue(counts.firstMatch.waitForExistence(timeout: 5))
            // The background grid also exposes a selected-count label. Bind
            // the visible fullscreen count by its observed unique frame.
            let visibleCounts = counts.allElementsBoundByAccessibilityElement.filter {
                let f = $0.frame
                return f.minX >= 330 && f.maxX <= 405 && f.minY >= 700 && f.maxY <= 750
            }
            XCTAssertEqual(visibleCounts.count, 1)
            try requireNoRecordedFailure()
        }
        // The legacy gallery photo itself has no image AX node. Inspect the
        // displayed pixels of our known blue/white synthetic fixture as well
        // as its exact caption, destination and selected-photo count.
        guard let cg = app.screenshot().image.cgImage else { throw Refused.action }
        var pixels = [UInt8](repeating: 0, count: 402 * 874 * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 402, height: 874,
                bitsPerComponent: 8, bytesPerRow: 402 * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 402, height: 874))
            return true
        }
        guard rendered else { throw Refused.action }
        var blue = 0; var white = 0
        for y in 304..<570 {
            for x in 5..<397 {
                let i = (y * 402 + x) * 4
                let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                if abs(r - 32) <= 8 && abs(g - 59) <= 8 && abs(b - 138) <= 8 { blue += 1 }
                if r > 230 && g > 230 && b > 230 { white += 1 }
            }
        }
        if selected {
            var badgeBlue = 0; var badgeWhite = 0
            for y in 49..<88 {
                for x in 358..<397 {
                    let i = (y * 402 + x) * 4
                    let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                    if r < 30 && g > 100 && g < 170 && b > 230 { badgeBlue += 1 }
                    if r > 230 && g > 230 && b > 230 { badgeWhite += 1 }
                }
            }
            guard badgeBlue > 450 && badgeWhite > 50 else { throw Refused.action }
        }
        guard blue > 85_000 && white > 100 else {
            screenshot(app, "Synthetic gallery pixel gate refused; no Send")
            throw Refused.action
        }
    }

    func testGalleryImageHasDurableOwnedAttachment() async throws {
        let app = try openChat(); defer { app.terminate() }
        try replace(app, expected: "", with: markerMedia)
        try await checkpoint("media-draft")
        try expectTargetHeader(app)
        try button(app, labels: ["Send media"]).tap()
        try requireNoRecordedFailure()
        // iOS 26.5 may still show an actual prompt after simctl Photos grant.
        // Handle only this observed permission before any subsequent app tap.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Разрешить полный доступ"]
        if allow.waitForExistence(timeout: 3) {
            allow.tap()
            try requireNoRecordedFailure()
            XCTAssertTrue(springboard.alerts.firstMatch.waitForNonExistence(timeout: 10))
            try requireNoRecordedFailure()
        }
        guard springboard.alerts.count == 0,
              let label = env["NEXUS_QA_GALLERY_ASSET_LABEL"], label.hasPrefix("Photo ") else { throw Refused.fixture }
        let photos = app.images.matching(NSPredicate(format: "label == %@", label))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(photos.count, 1)
        try requireNoRecordedFailure()
        photos.firstMatch.tap()
        try requireNoRecordedFailure()
        XCTAssertTrue(app.staticTexts["Команда Nexus · Демо"].waitForExistence(timeout: 5))
        try expectGalleryImage(app, selected: false)
        // These two legacy controls have no AX labels. Their observed centers
        // are fenced by the exact 402x874 fixture, destination/caption/pixels.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 377.5, dy: 68.5)).tap()
        try requireNoRecordedFailure()
        try expectGalleryImage(app, selected: true)
        screenshot(app, "Exactly one selected synthetic gallery photo and exact caption")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 353, dy: 827)).tap()
        try requireNoRecordedFailure()
        try await checkpoint("media-ack")
        try expectInput(app, "")
        screenshot(app, "Gallery photo and caption after durable local enqueue")
        app.terminate()
        let reopened = try openChat(); defer { reopened.terminate() }
        try await checkpoint("media-restarted")
        try expectInput(reopened, "")
        screenshot(reopened, "Gallery attachment survives process restart")
    }

    private func heldSend(marker: String, phase: String, prefix: String) async throws {
        let app = try openChat(hold: phase); defer { app.terminate() }
        try replace(app, expected: "", with: marker)
        try await checkpoint(prefix + "-draft")
        try button(app, labels: ["Send", "Отправить"]).tap()
        try await checkpoint(prefix + "-held")
        // Neither a Rust admission nor an unacknowledged native commit alone
        // authorizes the asynchronous UI action to erase the visible editor.
        try expectInput(app, marker)
        screenshot(app, "Held " + phase + " with visible original editor")
    }

    private func recoveredSend(prefix: String) async throws {
        let app = try openChat(); defer { app.terminate() }
        try await checkpoint(prefix + "-recovered")
        try expectInput(app, "")
        screenshot(app, "Recovered " + prefix + " command and cleared own draft")
        app.terminate()
        let reopened = try openChat(); defer { reopened.terminate() }
        try await checkpoint(prefix + "-recovered-twice")
        try expectInput(reopened, "")
    }

    func testHoldAfterRustAdmission() async throws {
        try await heldSend(marker: markerAdmit, phase: "AFTER_ADMIT", prefix: "admit")
    }

    func testRecoverAfterRustAdmission() async throws {
        try await recoveredSend(prefix: "admit")
    }

    func testHoldAfterNativeCommitBeforeAck() async throws {
        try await heldSend(marker: markerCommit, phase: "AFTER_NATIVE_COMMIT", prefix: "commit")
    }

    func testRecoverAfterNativeCommitBeforeAck() async throws {
        try await recoveredSend(prefix: "commit")
    }

    func testHoldPreparedUnchangedEditor() async throws {
        try await heldSend(marker: markerUnchanged, phase: "AFTER_PREPARE", prefix: "unchanged")
    }

    func testRecoverPreparedUnchangedEditor() async throws {
        // No user edit happened after preparation. A new controller must not
        // incorrectly turn the old consumed text into an unrelated fresh draft.
        try await recoveredSend(prefix: "unchanged")
    }
}
