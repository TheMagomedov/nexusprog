import Foundation
import NexusCore
import NexusDomain
import SwiftUI

struct ConversationAudioPlaylistKey: EnvironmentKey {
    static let defaultValue: (@MainActor (NexusAudioPlaybackSession, NexusAudioPlaybackItem) -> Void)? = nil
}

extension EnvironmentValues {
    var conversationAudioPlaylist: (@MainActor (NexusAudioPlaybackSession, NexusAudioPlaybackItem) -> Void)? {
        get { self[ConversationAudioPlaylistKey.self] }
        set { self[ConversationAudioPlaylistKey.self] = newValue }
    }
}

@MainActor enum ConversationAudioPlaylist {
    static func configure(session: NexusAudioPlaybackSession, store: MessagingStore,
                          startingAt anchor: NexusAudioPlaybackItem) {
        guard !store.isRevoked, anchor.isVoice else { return }
        let items = store.messages.flatMap { message -> [NexusAudioPlaybackItem] in
            guard message.accountID == anchor.destination.accountID,
                  message.chatID == anchor.destination.chatID,
                  case let .media(_, attachments) = message.content else { return [] }
            return attachments.compactMap { attachment in
                guard attachment.kind == .voice, !attachment.isProtected, !attachment.isViewOnce else { return nil }
                return NexusAudioPlaybackItem(
                    destination: NexusAudioPlaybackDestination(accountID: message.accountID,
                        chatID: message.chatID, messageID: message.messageID,
                        clientMessageID: message.clientMessageID, chatTitle: anchor.destination.chatTitle),
                    assetID: attachment.assetID, documentRevision: attachment.documentRevision,
                    title: message.senderDisplayName ?? anchor.title, isVoice: true,
                    durationSeconds: attachment.duration.map { Double($0.components.seconds) } ?? 0
                )
            }
        }
        session.configurePlaylist(items, startingAt: anchor, resolve: { [weak store] item in
            guard let store, !store.isRevoked else { throw NexusError.cancelled }
            return try await store.resolvePlaylistAudio(item)
        }, failure: { [weak store] item in
            guard let store, !store.isRevoked,
                  let message = store.message(clientMessageID: item.destination.clientMessageID),
                  case let .media(_, attachments) = message.content,
                  let attachment = attachments.first(where: { $0.assetID == item.assetID }),
                  attachment.kind == .voice, !attachment.isProtected, !attachment.isViewOnce,
                  attachment.documentRevision == item.documentRevision else { return }
            store.mediaPlaybackFailed(attachment)
        })
    }
}
