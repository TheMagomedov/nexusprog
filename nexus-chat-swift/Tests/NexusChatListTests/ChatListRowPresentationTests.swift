import Foundation
import NexusDomain
import XCTest
@testable import NexusChatList

final class ChatListRowPresentationTests: XCTestCase {
    func testUnreadAndMentionBadgesTakeThePinSlotWithoutLosingPinnedState() {
        var chat = ChatSummary(accountID: AccountID("account"), chatID: ChatID("chat"),
                               kind: .personal, title: "Chat", isPinned: true)
        XCTAssertTrue(ChatListRowPresentation.showsPin(chat))
        chat.unreadCount = 3
        XCTAssertFalse(ChatListRowPresentation.showsPin(chat))
        XCTAssertTrue(chat.isPinned, "Visual badge precedence must not change chat ordering")
        chat.unreadCount = 0
        chat.mentionCount = 1
        XCTAssertFalse(ChatListRowPresentation.showsPin(chat))
        chat.mentionCount = 0
        XCTAssertTrue(ChatListRowPresentation.showsPin(chat))
        chat.isPinned = false
        XCTAssertFalse(ChatListRowPresentation.showsPin(chat))
    }

    func testReceiptProjectionNeverInventsReadStateAndDraftSuppressesOldReceipt() {
        XCTAssertNil(ChatListRowPresentation.delivery(nil, draft: nil, kind: .personal))
        for state in [MessageDeliveryState.preparing, .queued, .submitting, .accepted, .delivered, .read, .failed] {
            XCTAssertEqual(ChatListRowPresentation.delivery(state, draft: nil, kind: .personal), state)
            XCTAssertNil(ChatListRowPresentation.delivery(state, draft: "Unsent text", kind: .personal))
            XCTAssertNil(ChatListRowPresentation.delivery(state, draft: nil, kind: .saved))
            XCTAssertNil(ChatListRowPresentation.delivery(state, draft: nil, kind: .secret))
        }
        XCTAssertNil(ChatListRowPresentation.delivery(.deleted, draft: nil, kind: .group))
        XCTAssertEqual(ChatListRowPresentation.delivery(.accepted, draft: " \n ", kind: .group), .accepted)
    }

    func testDraftNormalizationPreservesComposedCharactersAndDoesNotCreateEmptyMarker() {
        XCTAssertNil(ChatListRowPresentation.visibleDraft(nil))
        XCTAssertNil(ChatListRowPresentation.visibleDraft(" \n\t"))
        XCTAssertEqual(ChatListRowPresentation.visibleDraft("  Привет 👨‍👩‍👧‍👦"), "  Привет 👨‍👩‍👧‍👦")
        let draft = String(repeating: "👨‍👩‍👧‍👦", count: 600)
        XCTAssertEqual(ChatListRowPresentation.visibleDraft(draft)?.count, 512)
    }

    func testReceiptAccessibilityDistinguishesQueuedAcceptedDeliveredAndReadInBothLanguages() {
        for locale in [Locale(identifier: "en"), Locale(identifier: "ru")] {
            let labels = [MessageDeliveryState.queued, .accepted, .delivered, .read, .failed]
                .map { ChatListRowPresentation.deliveryLabel($0, locale: locale) }
            XCTAssertEqual(Set(labels).count, labels.count)
            XCTAssertTrue(labels.allSatisfy { !$0.isEmpty })
        }
        XCTAssertEqual(ChatListRowPresentation.deliveryLabel(.queued, locale: Locale(identifier: "en")), "Waiting to send")
        XCTAssertEqual(ChatListRowPresentation.deliveryLabel(.accepted, locale: Locale(identifier: "ru")), "Отправлено")
    }
}
