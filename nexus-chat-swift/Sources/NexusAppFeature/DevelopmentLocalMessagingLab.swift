#if DEBUG
import Foundation
import NexusCore
import NexusDomain
import NexusMessaging

/// An explicitly enabled, simulator-only transport for exercising the real
/// repository and SQLite outbox. No request is sent to a production server.
actor DevelopmentLocalMessagingLab: MessagingRemoteAPIProtocol {
    enum NetworkMode: String, Sendable {
        case online, offline, slow, reconnect
        case lostResponse = "lost-response"
    }

    private struct Snapshot: Codable {
        var messages: [Message] = []
        var seededConversations: Set<String> = []
    }

    private let storageURL: URL
    private let mediaDirectory: URL
    private var network: NetworkMode
    private let reconnectAt: Date
    private let responseDelay: Duration
    private var snapshot: Snapshot?

    init(storageURL: URL, network: NetworkMode = .online,
         responseDelay: Duration = .milliseconds(900)) {
        self.storageURL = storageURL
        mediaDirectory = storageURL.deletingLastPathComponent()
            .appendingPathComponent("local-media", isDirectory: true)
        self.network = network
        reconnectAt = Date().addingTimeInterval(6)
        self.responseDelay = responseDelay
    }

    static func configuredForCurrentProcess() -> DevelopmentLocalMessagingLab? {
        #if targetEnvironment(simulator)
        let process = ProcessInfo.processInfo
        guard process.arguments.contains("--nexus-local-lab"),
              process.arguments.contains("--nexus-ui-preview"),
              process.arguments.contains("--nexus-ui-auth-signed-out"),
              process.environment["NEXUS_UI_TEST_PREVIEW"] == "1",
              process.environment["NEXUS_UI_TEST_AUTH_MODE"] == "signed-out",
              let rawID = process.environment["NEXUS_UI_TEST_AUTH_RUN_ID"],
              let runID = UUID(uuidString: rawID) else { return nil }
        let mode = NetworkMode(rawValue:
            process.environment["NEXUS_LOCAL_NETWORK"] ?? "online") ?? .online
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "NexusUIAuth-" + runID.uuidString.lowercased(), isDirectory: true
        )
        return DevelopmentLocalMessagingLab(
            storageURL: root.appendingPathComponent("local-server.json"), network: mode
        )
        #else
        return nil
        #endif
    }

    func setNetworkMode(_ mode: NetworkMode) { network = mode }

    func fetchMessages(context: MessagingContext, before: PageCursor?, limit: Int)
        async throws -> Page<Message>
    {
        try await awaitNetwork()
        let key = conversationKey(context)
        if !(try load()).seededConversations.contains(key) {
            let seed = try await DevelopmentPreviewMessagingAPI().fetchMessages(
                context: context, before: nil, limit: 200
            )
            var state = try load()
            if state.seededConversations.insert(key).inserted {
                state.messages.append(contentsOf: seed.items)
                try save(state)
            }
        }
        let beforeSequence = before.flatMap { Int64($0.value) }
        let all = try load().messages.filter {
            $0.accountID == context.accountID && $0.chatID == context.chatID
                && (beforeSequence == nil || ($0.sequence ?? .max) < beforeSequence!)
        }.sorted { ($0.sequence ?? 0) < ($1.sequence ?? 0) }
        let values = Array(all.suffix(max(1, min(limit, 200))))
        return Page(items: values, next: all.count > values.count
            ? values.first?.sequence.map { PageCursor(String($0)) } : nil)
    }

    func sendText(context: MessagingContext, text: String,
                  clientMessageID: ClientMessageID) async throws -> Message {
        try await awaitNetwork()
        return try commit(context: context, content: .text(text),
                          clientMessageID: clientMessageID)
    }

    func sendReply(context: MessagingContext, text: String,
                   replyToMessageID: MessageID, clientMessageID: ClientMessageID)
        async throws -> Message
    {
        try await awaitNetwork()
        return try commit(context: context, content: .text(text),
                          clientMessageID: clientMessageID, replyTo: replyToMessageID)
    }

    func sendAttachment(context: MessagingContext, draft: MessagingAttachmentDraft,
                        clientMessageID: ClientMessageID) async throws -> Message {
        try await awaitNetwork()
        if let existing = try existingMessage(context, clientMessageID) { return existing }
        guard case let .file(file) = draft, file.localFileURL.isFileURL else {
            throw NexusError.forbidden
        }
        try FileManager.default.createDirectory(at: mediaDirectory,
                                                withIntermediateDirectories: true)
        let destination = mediaDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(file.localFileURL.pathExtension)
        try FileManager.default.copyItem(at: file.localFileURL, to: destination)
        let size = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let media = MediaAttachment(
            assetID: AssetID(UUID().uuidString), kind: file.kind.mediaKind,
            remoteURL: destination, fileName: file.fileName, mimeType: file.mimeType,
            byteCount: Int64(size), duration: file.durationSeconds.map { .seconds($0) },
            waveformSamples: file.waveformSamples
        )
        do {
            return try commit(context: context,
                              content: .media(caption: file.caption, attachments: [media]),
                              clientMessageID: clientMessageID)
        } catch {
            // A simulated lost response occurs after durable acceptance; its
            // media remains owned by the local server, just as on a real server.
            if (try? existingMessage(context, clientMessageID)) == nil {
                try? FileManager.default.removeItem(at: destination)
            }
            throw error
        }
    }

    func editMessage(context: MessagingContext, messageID: MessageID, text: String)
        async throws
    {
        try await awaitNetwork()
        try mutate(context: context, messageID: messageID) {
            $0.content = .text(text)
            $0.editedAt = Date()
            $0.version += 1
        }
    }

    func deleteMessage(context: MessagingContext, messageID: MessageID,
                       scope: MessageDeletionScope) async throws {
        try await awaitNetwork()
        try mutate(context: context, messageID: messageID) {
            $0.content = .deleted
            $0.version += 1
        }
    }

    func markRead(context: MessagingContext, through messageID: MessageID) async throws {
        try await awaitNetwork()
    }

    func searchMessages(context: MessagingContext, query: String, limit: Int)
        async throws -> [Message]
    {
        try await awaitNetwork()
        return Array(try load().messages.filter {
            guard $0.accountID == context.accountID, $0.chatID == context.chatID,
                  case let .text(text) = $0.content else { return false }
            return text.localizedCaseInsensitiveContains(query)
        }.suffix(max(0, min(limit, 200))))
    }

    func resolveOrdinaryMediaURL(context: MessagingContext, attachment: MediaAttachment,
                                 preferThumbnail: Bool, forceRefresh: Bool)
        async throws -> URL
    {
        let all = try load().messages.filter {
            $0.accountID == context.accountID && $0.chatID == context.chatID
        }
        guard all.contains(where: {
            guard case let .media(_, values) = $0.content else { return false }
            return values.contains(where: { $0 == attachment })
        }), let url = attachment.remoteURL, url.isFileURL,
        url.resolvingSymlinksInPath().path.hasPrefix(
            mediaDirectory.resolvingSymlinksInPath().path + "/"
        ), FileManager.default.fileExists(atPath: url.path) else { throw NexusError.notFound }
        return url
    }

    func prepareOrdinaryDocument(context: MessagingContext, attachment: MediaAttachment)
        async throws -> URL
    {
        try await resolveOrdinaryMediaURL(context: context, attachment: attachment,
                                          preferThumbnail: false, forceRefresh: false)
    }

    private func awaitNetwork() async throws {
        try Task.checkCancellation()
        if network == .offline || (network == .reconnect && Date() < reconnectAt) {
            throw NexusError.transport
        }
        if network == .slow { try await Task.sleep(for: responseDelay) }
        try Task.checkCancellation()
    }

    private func existingMessage(_ context: MessagingContext, _ clientID: ClientMessageID)
        throws -> Message?
    {
        try load().messages.first {
            $0.accountID == context.accountID && $0.chatID == context.chatID
                && $0.clientMessageID == clientID
        }
    }

    private func commit(context: MessagingContext, content: MessageContent,
                        clientMessageID: ClientMessageID, replyTo: MessageID? = nil)
        throws -> Message
    {
        if let existing = try existingMessage(context, clientMessageID) { return existing }
        guard context.sendPolicy == .allowed else { throw NexusError.forbidden }
        var state = try load()
        let sequence = max(100, state.messages.compactMap(\.sequence).max() ?? 0) + 1
        let message = Message(
            accountID: context.accountID, chatID: context.chatID,
            messageID: MessageID("local-server-\(UUID().uuidString)"),
            clientMessageID: clientMessageID, senderID: context.currentUserID,
            content: content, createdAt: Date(), sequence: sequence, version: 1,
            deliveryState: .accepted, replyToMessageID: replyTo, isOutgoing: true
        )
        state.messages.append(message)
        try save(state)
        if network == .lostResponse { throw NexusError.timeout }
        return message
    }

    private func mutate(context: MessagingContext, messageID: MessageID,
                        update: (inout Message) -> Void) throws {
        var state = try load()
        guard let index = state.messages.firstIndex(where: {
            $0.accountID == context.accountID && $0.chatID == context.chatID
                && $0.messageID == messageID
        }) else { throw NexusError.notFound }
        update(&state.messages[index])
        try save(state)
    }

    private func conversationKey(_ context: MessagingContext) -> String {
        "\(context.accountID.rawValue)\u{001F}\(context.chatID.rawValue)"
    }

    private func load() throws -> Snapshot {
        if let snapshot { return snapshot }
        let value: Snapshot
        if FileManager.default.fileExists(atPath: storageURL.path) {
            value = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: storageURL))
        } else {
            value = Snapshot()
        }
        snapshot = value
        return value
    }

    private func save(_ value: Snapshot) throws {
        try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: storageURL, options: .atomic)
        snapshot = value
    }
}
#endif
