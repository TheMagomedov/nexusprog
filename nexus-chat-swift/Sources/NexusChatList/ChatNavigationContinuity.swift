import NexusDomain
import SwiftUI

/// Stable identity shared by a chat-list row and the conversation destination.
///
/// Presentation fields such as title, unread count and avatar can change while
/// the conversation is open. Keeping them out of this identity lets an
/// interactive pop return to the same server-authored row after a refresh.
public struct ChatNavigationTransitionID: Hashable, Sendable {
    public let accountID: AccountID
    public let chatID: ChatID

    public init(accountID: AccountID, chatID: ChatID) {
        self.accountID = accountID
        self.chatID = chatID
    }

    public init(chat: ChatSummary) {
        self.init(accountID: chat.accountID, chatID: chat.chatID)
    }
}

enum ChatNavigationMotionPolicy {
    static func allowsSharedElementMotion(reduceMotion: Bool) -> Bool {
        !reduceMotion
    }
}

/// Search, inbox and archive own independent native List positions. A nil
/// update is intentionally ignored: SwiftUI emits one when a List temporarily
/// leaves the hierarchy during a push, and treating that as user scrolling
/// would lose the exact return position.
enum ChatListScrollSurface: Hashable, Sendable {
    case chats(ChatListScope)
    case search(ChatListScope)
}

struct ChatListScrollContinuityState: Equatable, Sendable {
    private var anchors: [ChatListScrollSurface: ChatID] = [:]

    func anchor(for surface: ChatListScrollSurface) -> ChatID? {
        anchors[surface]
    }

    mutating func record(
        _ chatID: ChatID?,
        for surface: ChatListScrollSurface
    ) {
        guard let chatID else { return }
        anchors[surface] = chatID
    }

    mutating func reconcile(
        availableChatIDs: some Sequence<ChatID>,
        for surface: ChatListScrollSurface
    ) {
        guard let anchor = anchors[surface] else { return }
        guard !availableChatIDs.contains(anchor) else { return }
        anchors[surface] = nil
    }
}

private struct ChatNavigationTransitionSourceModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sourceID: ChatNavigationTransitionID
    let namespace: Namespace.ID?

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        if let namespace,
           ChatNavigationMotionPolicy.allowsSharedElementMotion(
               reduceMotion: reduceMotion
           )
        {
            if #available(iOS 18.0, *) {
                content.matchedTransitionSource(
                    id: sourceID,
                    in: namespace
                )
            } else {
                content
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    func nexusChatNavigationTransitionSource(
        chat: ChatSummary,
        namespace: Namespace.ID?
    ) -> some View {
        modifier(ChatNavigationTransitionSourceModifier(
            sourceID: ChatNavigationTransitionID(chat: chat),
            namespace: namespace
        ))
    }
}
