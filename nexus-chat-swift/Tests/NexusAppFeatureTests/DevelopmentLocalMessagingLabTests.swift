#if DEBUG
import Foundation
import NexusCore
import NexusDomain
import NexusMessaging
import Testing
@testable import NexusAppFeature

@Suite("Persistent isolated local messaging lab")
struct DevelopmentLocalMessagingLabTests {
    @Test("accepted text and edits survive recreation, preserving client identity")
    func persistentTextAndEdits() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("server.json")
        let first = DevelopmentLocalMessagingLab(storageURL: url)
        let context = context()
        let message = try await first.sendText(context: context, text: "Before",
                                               clientMessageID: ClientMessageID("client"))
        try await first.editMessage(context: context, messageID: try #require(message.messageID),
                                    text: "After")
        let relaunched = DevelopmentLocalMessagingLab(storageURL: url)
        let page = try await relaunched.fetchMessages(context: context, before: nil, limit: 100)
        let restored = try #require(page.items.first { $0.clientMessageID == message.clientMessageID })
        #expect(restored.messageID == message.messageID)
        #expect(restored.content == .text("After"))
        #expect(restored.version == 2)
        let secondChat = self.context(chat: "second")
        let otherPage = try await relaunched.fetchMessages(context: secondChat, before: nil, limit: 100)
        #expect(!otherPage.items.contains { $0.clientMessageID == message.clientMessageID })
    }

    @Test("lost response and process restart cannot duplicate an accepted send")
    func acceptedButResponseLost() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("server.json")
        let context = context()
        let clientID = ClientMessageID("stable-client-id")
        let first = DevelopmentLocalMessagingLab(storageURL: url, network: .lostResponse)
        await #expect(throws: NexusError.timeout) {
            try await first.sendText(context: context, text: "One copy", clientMessageID: clientID)
        }
        let relaunched = DevelopmentLocalMessagingLab(storageURL: url, network: .lostResponse)
        let accepted = try await relaunched.sendText(context: context, text: "One copy",
                                                     clientMessageID: clientID)
        let page = try await relaunched.fetchMessages(context: context, before: nil, limit: 100)
        #expect(page.items.filter { $0.clientMessageID == clientID }.count == 1)
        #expect(accepted.deliveryState == .accepted)
    }

    @Test("offline failure leaves no server message; recovery accepts the same identity")
    func offlineAndRecovery() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let lab = DevelopmentLocalMessagingLab(storageURL: root.appendingPathComponent("server.json"),
                                               network: .offline)
        await #expect(throws: NexusError.transport) {
            try await lab.sendText(context: context(), text: "Queued",
                                   clientMessageID: ClientMessageID("offline"))
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("server.json").path))
        await lab.setNetworkMode(.online)
        let message = try await lab.sendText(context: context(), text: "Queued",
                                             clientMessageID: ClientMessageID("offline"))
        #expect(message.deliveryState == .accepted)
    }

    @Test("uploaded media owns a durable copy independent of the composer source")
    func durableMedia() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("example.txt")
        try Data("Local file".utf8).write(to: source)
        let url = root.appendingPathComponent("server.json")
        let first = DevelopmentLocalMessagingLab(storageURL: url)
        let context = context()
        let message = try await first.sendAttachment(context: context, draft: .file(.init(
            kind: .document, localFileURL: source, mimeType: "text/plain"
        )), clientMessageID: ClientMessageID("file"))
        try FileManager.default.removeItem(at: source)
        guard case let .media(_, media) = message.content else {
            Issue.record("Missing media"); return
        }
        let attachment = try #require(media.first)
        let relaunched = DevelopmentLocalMessagingLab(storageURL: url)
        let restoredURL = try await relaunched.prepareOrdinaryDocument(context: context,
                                                                       attachment: attachment)
        #expect(try Data(contentsOf: restoredURL) == Data("Local file".utf8))
        await #expect(throws: NexusError.notFound) {
            try await relaunched.prepareOrdinaryDocument(context: self.context(chat: "other"),
                                                         attachment: attachment)
        }
    }

    @Test("a damaged local server snapshot is reported and never silently overwritten")
    func corruptSnapshotRemainsIntact() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("server.json")
        let data = Data("invalid snapshot".utf8)
        try data.write(to: url)
        let lab = DevelopmentLocalMessagingLab(storageURL: url)
        await #expect(throws: (any Error).self) {
            try await lab.sendText(context: context(), text: "Must not replace",
                                   clientMessageID: ClientMessageID("client"))
        }
        #expect(try Data(contentsOf: url) == data)
    }

    private func context(chat: String = "chat") -> MessagingContext {
        MessagingContext(accountID: AccountID("local-account"), chatID: ChatID(chat),
                         currentUserID: UserID("local-account"), chatKind: .personal)
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
}
#endif
