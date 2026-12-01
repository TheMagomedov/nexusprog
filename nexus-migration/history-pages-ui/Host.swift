import Foundation
import NexusCore
import NexusDomain
import NexusMessaging
import NexusPersistence
import SwiftUI

private struct OfflineRemote: MessagingRemoteAPIProtocol {
    func fetchMessages(context: MessagingContext, before: PageCursor?, limit: Int) async throws -> Page<Message> {
        throw NexusError.transport
    }

    func sendText(context: MessagingContext, text: String, clientMessageID: ClientMessageID) async throws -> Message {
        throw NexusError.transport
    }
}

@main struct HistoryPagesQA: App {
    var body: some Scene {
        WindowGroup { Conversation() }
    }
}

private struct Conversation: View {
    @State private var store: MessagingStore?
    @State private var error: String?
    private let owner = MessagingContext(accountID: AccountID("history-qa"), chatID: ChatID("history"), currentUserID: UserID("me"), chatKind: .personal)

    var body: some View {
        Group {
            if let store {
                NexusConversationView(store: store, title: "Offline history", chatKind: .personal)
                    .onChange(of: store.messageIdentities, initial: true) { _, _ in
                        record(store)
                    }
            } else if let error {
                Text(error)
            } else {
                ProgressView()
            }
        }
        .task {
            guard store == nil else { return }
            do {
                let directory = try fixtureDirectory()
                let path = directory.appendingPathComponent("history.sqlite").path
                if ProcessInfo.processInfo.arguments.contains("--seed") {
                    guard !FileManager.default.fileExists(atPath: path) else { throw NexusError.conflict(code: "fixture_exists") }
                    let db = try NexusDatabase(path: path)
                    let messages = (0..<249).map { index in
                        let id = String(format: "%03d", index)
                        return Message(accountID: owner.accountID, chatID: owner.chatID, messageID: MessageID("s-" + id),
                                       clientMessageID: ClientMessageID(id), senderID: UserID("peer"), content: .text("Offline row " + id),
                                       createdAt: Date(timeIntervalSince1970: 1_700_000_000.875),
                                       sequence: index < 120 ? 42 : nil, version: 1, deliveryState: .delivered, isOutgoing: false)
                    }
                    try await db.upsert(messages)
                    error = "Fixture saved"
                    return
                }
                guard FileManager.default.fileExists(atPath: path) else { throw NexusError.storage }
                let db = try NexusDatabase(path: path)
                let repository = MessagingRepository(context: owner, remote: OfflineRemote(), cache: db, drafts: db)
                store = MessagingStore(repository: repository, pageSize: 61)
            } catch {
                self.error = "QA fixture failed: \(error)"
            }
        }
    }

    private func fixtureDirectory() throws -> URL {
        guard let id = ProcessInfo.processInfo.environment["NEXUS_HISTORY_QA_RUN"], let uuid = UUID(uuidString: id) else {
            throw NexusError.storage
        }
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let path = support.appendingPathComponent(uuid.uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        return path
    }

    private func record(_ store: MessagingStore) {
        guard !store.messages.isEmpty else { return }
        let ids = store.messageIdentities.map(\.rawValue)
        let report: [String: Any] = ["count": ids.count, "ids": ids, "hasMore": store.hasMore,
                                     "scopeMatches": store.messages.allSatisfy { $0.accountID == owner.accountID && $0.chatID == owner.chatID }]
        do {
            let path = try fixtureDirectory().appendingPathComponent("page-" + String(ids.count) + ".json")
            try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]).write(to: path, options: .atomic)
        } catch { self.error = "QA recording failed" }
    }
}
