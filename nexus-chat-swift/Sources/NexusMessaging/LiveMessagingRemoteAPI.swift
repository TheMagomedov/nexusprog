import CryptoKit
import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence

/// Produced only by a decoded, account-owned deletion at the stable client-id lookup.
struct RESTAttachmentDeletedCommit: Error {
    let attempt: UInt64
    let server: String
}

/// Native implementation of the verified legacy text and file-backed media
/// contracts. Contact/location/poll/checklist documents are strict
/// receive-only renderers; their typed send contracts remain fail-closed.
public struct LiveMessagingRemoteAPI: MessagingRemoteAPIProtocol, Sendable {
    private let client: any NexusHTTPClient
    private let mediaBaseURL: URL?
    private let attachmentUploadLimitProvider:
        any MessagingAttachmentUploadLimitProviding
    private let attachmentTransportCeiling: Int64
    private let ordinaryMedia: (any OrdinaryMediaResourceResolving)?

    public init(
        client: any NexusHTTPClient,
        mediaBaseURL: URL? = nil,
        ordinaryMediaResolver:
            (any OrdinaryMediaResourceResolving)? = nil,
        maximumUploadBytes: Int64 = MessagingAttachmentLimits.maximumUploadBytes
    ) {
        self.client = client
        self.mediaBaseURL = mediaBaseURL
        attachmentUploadLimitProvider =
            FixedMessagingAttachmentUploadLimitProvider(maximumUploadBytes)
        attachmentTransportCeiling = max(1, maximumUploadBytes)
        if let ordinaryMediaResolver {
            ordinaryMedia = ordinaryMediaResolver
        } else {
            ordinaryMedia = mediaBaseURL.map {
                OrdinaryMediaResourceService(
                    client: client,
                    mediaBaseURL: $0
                )
            }
        }
    }

    public init(
        client: any NexusHTTPClient,
        mediaBaseURL: URL? = nil,
        ordinaryMediaResolver:
            (any OrdinaryMediaResourceResolving)? = nil,
        attachmentUploadLimitProvider:
            any MessagingAttachmentUploadLimitProviding,
        attachmentTransportCeiling: Int64 =
            MessagingAttachmentLimits.maximumUploadBytes
    ) {
        self.client = client
        self.mediaBaseURL = mediaBaseURL
        self.attachmentUploadLimitProvider = attachmentUploadLimitProvider
        self.attachmentTransportCeiling = max(1, attachmentTransportCeiling)
        if let ordinaryMediaResolver {
            ordinaryMedia = ordinaryMediaResolver
        } else {
            ordinaryMedia = mediaBaseURL.map {
                OrdinaryMediaResourceService(
                    client: client,
                    mediaBaseURL: $0
                )
            }
        }
    }

    public func resolveOrdinaryMediaURL(
        context: MessagingContext,
        attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> URL {
        try await resolveOrdinaryMediaResource(
            context: context,
            attachment: attachment,
            preferThumbnail: preferThumbnail,
            forceRefresh: forceRefresh
        ).url
    }

    public func resolveOrdinaryMediaResource(
        context: MessagingContext,
        attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution {
        guard let ordinaryMedia else {
            throw OrdinaryMediaResourceError.unsupportedResource
        }
        return try await ordinaryMedia.freshResource(
            for: attachment,
            accountID: context.accountID,
            preferThumbnail: preferThumbnail,
            forceRefresh: forceRefresh
        )
    }

    public func prepareOrdinaryDocument(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> URL {
        try await prepareOrdinaryDocumentResource(
            context: context,
            attachment: attachment
        ).url
    }

    public func prepareOrdinaryDocumentResource(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> OrdinaryMediaResourceResolution {
        guard let ordinaryMedia else {
            throw OrdinaryMediaResourceError.unsupportedResource
        }
        return try await ordinaryMedia.prepareDocumentResource(
            attachment,
            accountID: context.accountID
        )
    }

    public func prepareOrdinaryMediaForSharing(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> URL {
        try await prepareOrdinaryMediaForSharingResource(
            context: context,
            attachment: attachment
        ).url
    }

    public func prepareOrdinaryMediaForSharingResource(
        context: MessagingContext,
        attachment: MediaAttachment
    ) async throws -> OrdinaryMediaResourceResolution {
        guard let ordinaryMedia else {
            throw OrdinaryMediaResourceError.unsupportedResource
        }
        return try await ordinaryMedia.prepareShareableMediaResource(
            attachment,
            accountID: context.accountID
        )
    }

    public func purgeOrdinaryMedia(context: MessagingContext) async {
        await ordinaryMedia?.purgePreparedDocuments(
            accountID: context.accountID
        )
    }

    public func fetchMessages(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> Page<Message> {
        try await fetchTimeline(
            context: context,
            before: before,
            limit: limit
        ).page
    }

    public func fetchTimeline(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> MessagingRemotePage {
        let boundedLimit = max(1, min(limit, 200))
        var query = [URLQueryItem(name: "limit", value: String(boundedLimit))]
        if let before {
            query.append(URLQueryItem(name: "before", value: before.value))
        }
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/messages/\(try pathSegment(context.chatID.rawValue))",
                query: query
            )
        )
        try response.requireSuccess()
        return try LegacyMessageCodec.decodeRemotePage(
            response.body,
            context: context,
            limit: boundedLimit,
            mediaBaseURL: mediaBaseURL
        )
    }

    public func sendText(
        context: MessagingContext,
        text: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        try await sendTextDocument(
            context: context,
            text: text,
            replyToMessageID: nil,
            clientMessageID: clientMessageID
        )
    }

    public func sendReply(
        context: MessagingContext,
        text: String,
        replyToMessageID: MessageID,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        try await sendTextDocument(
            context: context,
            text: text,
            replyToMessageID: replyToMessageID,
            clientMessageID: clientMessageID
        )
    }

    func sendTextDocument(
        context: MessagingContext,
        text: String,
        replyToMessageID: MessageID?,
        clientMessageID: ClientMessageID,
        claimFirstPost: (@Sendable () async throws -> Bool)? = nil,
        onRefusedPost: (@Sendable (Int) async throws -> Void)? = nil
    ) async throws -> Message {
        try MessageTextGuard.requirePlaintextAllowed(in: context)
        let text = try MessageTextGuard.normalizedAndValidated(text)
        if let replyToMessageID {
            _ = try pathSegment(
                replyToMessageID.rawValue,
                field: "reply_to_message_id"
            )
        }
        struct Body: Encodable, Sendable {
            let chatID: String
            let text: String
            let clientTempID: String
            let replyTo: String?
        }

        let clientTempID = try validatedClientTempID(clientMessageID.rawValue)
        if let reconciled = try await commitReconciler.reconciledMessage(
            context: context,
            clientMessageID: clientMessageID,
            requireCanonicalWindow: claimFirstPost != nil
        ) {
            switch reconciled.content {
            case .text, .deleted:
                return reconciled
            default:
                throw NexusError.decoding
            }
        }
        let body = Body(
            chatID: context.chatID.rawValue,
            text: text,
            clientTempID: clientTempID,
            replyTo: replyToMessageID?.rawValue
        )
        let encoded: Data
        do {
            encoded = try NexusJSON.encoder().encode(body)
        } catch {
            throw NexusError.invalidInput(
                field: "message",
                message: "Не удалось подготовить сообщение"
            )
        }
        // A receipt lookup returning 404 cannot release a previous uncertain
        // POST. Only a new durable reservation owns the initial transport.
        if let claimFirstPost, !(try await claimFirstPost()) { throw NexusError.transport }
        try Task.checkCancellation()
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: "/messages/",
                headers: [
                    "Content-Type": "application/json",
                    "Idempotency-Key": clientTempID,
                ],
                body: encoded,
                expectedAccountID: context.accountID,
                requiresCurrentCredentialOnResponse: true
            )
        )
        // These explicit POST responses allow reauthentication or the normal
        // Retry-After policy. A missing GET, timeout or 5xx cannot release it.
        if response.statusCode == 401 || response.statusCode == 429 {
            try await onRefusedPost?(response.statusCode)
        }
        try response.requireSuccess()
        if claimFirstPost != nil {
            try LegacyMessageCodec.requireOwnTextReceipt(response.body, context: context, client: clientMessageID)
        }
        let message = try LegacyMessageCodec.decodeReceipt(
            response.body,
            context: context,
            fallbackClientMessageID: clientMessageID,
            mediaBaseURL: mediaBaseURL
        )
        guard message.messageID != nil,
              message.sequence.map({ $0 >= 0 }) ?? true
        else {
            throw NexusError.decoding
        }
        return message
    }

    public func editMessage(
        context: MessagingContext,
        messageID: MessageID,
        text: String
    ) async throws {
        try MessageTextGuard.requirePlaintextAllowed(in: context)
        let text = try MessageTextGuard.normalizedAndValidated(text)
        struct Body: Encodable, Sendable { let text: String }
        let response = try await client.send(
            try APIRequest.json(
                method: .patch,
                path: "/messages/\(try pathSegment(messageID.rawValue, field: "message_id"))",
                body: Body(text: text),
                headers: ["Idempotency-Key": mutationOperationID()]
            )
        )
        try requireStatus(response, allowed: [200, 201, 204])
    }

    public func deleteMessage(
        context: MessagingContext,
        messageID: MessageID,
        scope: MessageDeletionScope
    ) async throws {
        _ = context
        let response = try await client.send(
            APIRequest(
                method: .delete,
                path: "/messages/\(try pathSegment(messageID.rawValue, field: "message_id"))",
                query: [URLQueryItem(
                    name: "for_everyone",
                    value: scope.legacyQueryValue
                )],
                headers: ["Idempotency-Key": mutationOperationID()]
            )
        )
        try requireStatus(response, allowed: [200, 204])
    }

    public func setReaction(
        context: MessagingContext,
        messageID: MessageID,
        emoji: String
    ) async throws {
        guard context.chatKind != .secret else { throw NexusError.forbidden }
        let emoji = try normalizedReaction(emoji)
        struct Body: Encodable, Sendable { let reaction: String }
        let response = try await client.send(
            try APIRequest.json(
                method: .post,
                path: "/reactions/\(try pathSegment(messageID.rawValue, field: "message_id"))",
                body: Body(reaction: emoji),
                headers: ["Idempotency-Key": mutationOperationID()]
            )
        )
        try requireStatus(response, allowed: [200, 201])
    }

    public func removeReaction(
        context: MessagingContext,
        messageID: MessageID
    ) async throws {
        guard context.chatKind != .secret else { throw NexusError.forbidden }
        let response = try await client.send(
            APIRequest(
                method: .delete,
                path: "/reactions/\(try pathSegment(messageID.rawValue, field: "message_id"))",
                headers: ["Idempotency-Key": mutationOperationID()]
            )
        )
        try requireStatus(response, allowed: [200, 204])
    }

    public func markRead(
        context: MessagingContext,
        through messageID: MessageID
    ) async throws {
        struct Body: Encodable, Sendable { let messageID: String }
        let response = try await client.send(
            try APIRequest.json(
                method: .post,
                path: "/chats/\(try pathSegment(context.chatID.rawValue))/read",
                body: Body(messageID: try nonempty(
                    messageID.rawValue,
                    field: "message_id"
                )),
                headers: ["Idempotency-Key": mutationOperationID()]
            )
        )
        try requireStatus(response, allowed: [200, 204])
    }

    public func fetchMessageWindow(context: MessagingContext, messageID: MessageID, before: Int, after: Int) async throws -> MessagingMessageWindow? {
        try MessageHistoryWindowCodec.requireContext(context)
        guard UUID(uuidString: messageID.rawValue) != nil else { throw NexusError.decoding }
        let before = max(0, min(100, before))
        let after = max(0, min(100, after))
        let response = try await client.send(APIRequest(
            method: .get, path: "/messages/window/\(messageID.rawValue)",
            query: [URLQueryItem(name: "before_limit", value: String(before)), URLQueryItem(name: "after_limit", value: String(after))],
            expectedAccountID: context.accountID
        ))
        try Task.checkCancellation()
        if response.statusCode == 404 { return nil }
        try response.requireSuccess()
        return try MessageHistoryWindowCodec.decode(response.body, context: context, target: messageID, before: before, after: after, mediaBaseURL: mediaBaseURL)
    }

    public func searchMessages(
        context: MessagingContext,
        query: String,
        limit: Int
    ) async throws -> [Message] {
        guard context.chatKind != .secret else { throw NexusError.forbidden }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.unicodeScalars.count >= 2 else {
            throw NexusError.invalidInput(
                field: "q",
                message: "Введите минимум 2 символа"
            )
        }
        guard query.unicodeScalars.count <= 200 else {
            throw NexusError.invalidInput(
                field: "q",
                message: "Поисковый запрос длиннее 200 символов"
            )
        }
        let boundedLimit = max(1, min(limit, 200))
        let response = try await client.send(
            APIRequest(
                method: .get,
                path: "/messages/search",
                query: [
                    URLQueryItem(name: "chat_id", value: context.chatID.rawValue),
                    URLQueryItem(name: "q", value: query),
                    URLQueryItem(name: "limit", value: String(boundedLimit)),
                ]
            )
        )
        try requireStatus(response, allowed: [200])
        return try LegacyMessageCodec.decodePage(
            response.body,
            context: context,
            limit: boundedLimit,
            mediaBaseURL: mediaBaseURL
        ).items
    }

    public func setPinned(
        context: MessagingContext,
        messageID: MessageID,
        pinned: Bool
    ) async throws {
        guard context.chatKind != .secret else { throw NexusError.forbidden }
        if context.chatKind == .group || context.chatKind == .channel {
            guard context.role == .owner || context.role == .admin else {
                throw NexusError.forbidden
            }
        }
        let encodedMessageID = try pathSegment(
            messageID.rawValue,
            field: "message_id"
        )
        let path = "/messages/\(encodedMessageID)/pin"
        let response = try await client.send(APIRequest(
            method: pinned ? .post : .delete,
            path: path,
            headers: ["Idempotency-Key": mutationOperationID()]
        ))
        try requireStatus(response, allowed: [200, 201, 204])
    }

    public func fetchForwardTargets(
        context: MessagingContext,
        limit: Int
    ) async throws -> [MessagingForwardTarget] {
        guard context.chatKind != .secret,
              context.sendPolicy.hasVerifiedConversationContext
        else { throw NexusError.forbidden }
        let response = try await client.send(APIRequest(
            method: .get,
            path: "/chats/"
        ))
        try requireStatus(response, allowed: [200])
        return try LegacyMessageCodec.decodeForwardTargets(
            response.body,
            context: context,
            limit: max(1, min(limit, 200))
        )
    }

    public func forwardMessage(
        context: MessagingContext,
        messageID: MessageID,
        target: MessagingForwardTarget,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        guard context.chatKind != .secret,
              context.sendPolicy.hasVerifiedConversationContext,
              target.accountID == context.accountID,
              target.chatID != context.chatID,
              target.isWritable
        else { throw NexusError.forbidden }
        _ = try validatedClientTempID(clientMessageID.rawValue)
        struct Body: Encodable, Sendable { let toChatID: String }
        let body: Data
        do {
            body = try NexusJSON.encoder().encode(Body(
                toChatID: target.chatID.rawValue
            ))
        } catch {
            throw NexusError.invalidInput(
                field: "to_chat_id",
                message: "Не удалось подготовить пересылку"
            )
        }
        let encodedMessageID = try pathSegment(
            messageID.rawValue,
            field: "message_id"
        )
        let response = try await client.send(
            APIRequest(
                method: .post,
                path: "/messages/\(encodedMessageID)/forward",
                headers: [
                    "Content-Type": "application/json",
                    "Idempotency-Key": clientMessageID.rawValue,
                ],
                body: body
            )
        )
        try requireStatus(response, allowed: [200, 201])
        let targetContext = MessagingContext(
            accountID: context.accountID,
            chatID: target.chatID,
            currentUserID: context.currentUserID,
            chatKind: target.kind,
            role: target.role
        )
        let message = try LegacyMessageCodec.decodeReceipt(
            response.body,
            context: targetContext,
            fallbackClientMessageID: clientMessageID,
            mediaBaseURL: mediaBaseURL
        )
        guard message.messageID != nil,
              message.sequence.map({ $0 >= 0 }) ?? true
        else {
            throw NexusError.decoding
        }
        return message
    }

    public func sendAttachment(
        context: MessagingContext, draft: MessagingAttachmentDraft, clientMessageID: ClientMessageID
    ) async throws -> Message {
        try await sendAttachment(context: context, draft: draft, clientMessageID: clientMessageID, session: nil)
    }

    public func sendAttachment(
        context: MessagingContext, draft: MessagingAttachmentDraft, clientMessageID: ClientMessageID,
        dispatch: RESTAttachmentDispatchSession
    ) async throws -> Message {
        try await sendAttachment(context: context, draft: draft, clientMessageID: clientMessageID, session: dispatch)
    }

    private typealias AttachmentStep = (session: RESTAttachmentDispatchSession, decision: RESTAttachmentDecision)

    private func sendAttachment(
        context: MessagingContext, draft: MessagingAttachmentDraft, clientMessageID: ClientMessageID,
        session: RESTAttachmentDispatchSession?
    ) async throws -> Message {
        try MessagingAttachmentGuard.requireAllowed(in: context)
        let clientTempID = try validatedClientTempID(
            clientMessageID.rawValue
        )
        let startingDecision: RESTAttachmentDecision?
        let ownedDraft: MessagingAttachmentDraft
        if let session {
            guard session.matches(accountID: context.accountID, chatID: context.chatID, senderID: context.currentUserID,
                                  clientMessageID: clientMessageID) else { throw NexusError.decoding }
            ownedDraft = try DurableOrdinaryAttachmentEnvelope.decode(session.record, context: context).draft
            guard ownedDraft == draft else { throw NexusError.decoding }
            let decision = try await session.inspect()
            // The backend has no readback route for a possibly completed file upload.
            guard decision.phase != "upload_uncertain" else { throw NexusError.transport }
            startingDecision = decision
        } else {
            ownedDraft = draft
            startingDecision = nil
        }
        let maximumUploadBytes: Int64
        if startingDecision == nil || startingDecision?.phase == "upload_ready" {
            maximumUploadBytes = try await MessagingAttachmentUploadLimitPolicy.requireConfirmed(
                from: attachmentUploadLimitProvider, transportCeiling: attachmentTransportCeiling)
        } else {
            // Looking up a commit or posting a known URL requires no new upload allowance.
            maximumUploadBytes = attachmentTransportCeiling
        }
        let metadata = try MessagingAttachmentGuard.validate(ownedDraft, maximumBytes: maximumUploadBytes)
        let assetID = AssetID(clientTempID)
        if let session, var decision = startingDecision {
            switch decision.phase {
            case "upload_ready":
                let url = try await uploadAttachment(context: context, metadata: metadata, clientTempID: clientTempID,
                                                     step: (session, decision))
                decision = try await session.uploaded(decision.attempt, url: url.absoluteString)
            case "message_ready":
                break
            case "message_uncertain", "legacy_uncertain", "accepted":
                if decision.phase != "accepted", !(try await session.reconcile(decision.attempt)) {
                    throw NexusError.transport
                }
                let uploadedURL = try decision.url.map { try absoluteUploadURL($0) }
                let expectedServer = decision.server.map { MessageID($0) }
                guard decision.phase != "accepted" || expectedServer != nil else { throw NexusError.decoding }
                guard let message = try await recoveredAttachment(context: context, clientID: clientMessageID,
                    metadata: metadata, assetID: assetID, url: uploadedURL, attempt: decision.attempt,
                    expectedServer: expectedServer), let serverID = message.messageID
                else { throw NexusError.transport }
                try await session.confirmed(decision.attempt, server: serverID.rawValue)
                return message
            default:
                throw NexusError.storage
            }
            guard decision.phase == "message_ready", let raw = decision.url else { throw NexusError.storage }
            let url = try absoluteUploadURL(raw)
            let message = try await postAttachment(context: context, metadata: metadata, clientID: clientMessageID,
                                                   assetID: assetID, uploadedURL: url, step: (session, decision))
            guard let serverID = message.messageID else { throw NexusError.decoding }
            try await session.confirmed(decision.attempt, server: serverID.rawValue)
            return message
        }
        if let message = try await recoveredAttachment(context: context, clientID: clientMessageID,
            metadata: metadata, assetID: assetID, url: nil) {
            return message
        }
        let url = try await uploadAttachment(context: context, metadata: metadata, clientTempID: clientTempID, step: nil)
        return try await postAttachment(context: context, metadata: metadata, clientID: clientMessageID,
                                        assetID: assetID, uploadedURL: url, step: nil)
    }

    private func recoveredAttachment(
        context: MessagingContext, clientID: ClientMessageID, metadata: ValidatedAttachmentMetadata,
        assetID: AssetID, url: URL?, attempt: UInt64? = nil, expectedServer: MessageID? = nil
    ) async throws -> Message? {
        guard let receipt = try await commitReconciler.receipt(context: context, clientMessageID: clientID)
        else { return nil }
        guard expectedServer == nil || receipt.messageID == expectedServer else { throw NexusError.decoding }
        if let attempt, receipt.deleted {
            throw RESTAttachmentDeletedCommit(attempt: attempt, server: receipt.messageID.rawValue)
        }
        return try await commitReconciler.projection(context: context, receipt: receipt,
            attachment: metadata.mediaAttachment(assetID: assetID, remoteURL: url), caption: metadata.caption)
    }

    private func uploadAttachment(
        context: MessagingContext, metadata: ValidatedAttachmentMetadata, clientTempID: String, step: AttachmentStep?
    ) async throws -> URL {
        let scoped = metadata.fileURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { metadata.fileURL.stopAccessingSecurityScopedResource() }
        }
        let multipart: MultipartFileBody
        do {
            multipart = try MultipartFileBody(
                fieldName: "file",
                fileName: metadata.fileName,
                mimeType: metadata.mimeType,
                fileURL: metadata.fileURL,
                expectedByteCount: metadata.byteCount, expectedResourceSHA256: step?.decision.resourceSHA256
            )
        } catch MultipartFileBodyError.resourceMismatch {
            throw NexusError.decoding
        } catch {
            throw NexusError.invalidInput(
                field: "file",
                message: "Файл изменился или недоступен перед отправкой"
            )
        }
        defer { multipart.removeTemporaryFile() }
        guard let requestBody = multipart.requestBody else {
            throw NexusError.invalidInput(
                field: "file",
                message: "Не удалось подготовить файл к отправке"
            )
        }
        try Task.checkCancellation()
        if let step {
            // An existing server operation cannot authorize this newly staged upload.
            guard try await commitReconciler.receipt(context: context, clientMessageID: ClientMessageID(clientTempID)) == nil
            else { throw NexusError.decoding }
            try Task.checkCancellation()
            guard try await step.session.claimUpload(step.decision.attempt) else { throw NexusError.transport }
        }
        let uploadResponse = try await client.send(
            APIRequest(
                method: .post,
                path: "/files/upload",
                headers: [
                    "Content-Type": multipart.contentType,
                    "Idempotency-Key": "attachment-upload-\(clientTempID)",
                ],
                fileBody: requestBody,
                allowsAuthenticationRetry: step == nil,
                expectedAccountID: context.accountID,
                requiresCurrentCredentialOnResponse: true,
                timeout: .seconds(120)
            )
        )
        try await requireAttachmentSuccess(uploadResponse, step: step, upload: true)
        return try decodeUploadedURL(uploadResponse.body)
    }

    private func postAttachment(
        context: MessagingContext, metadata: ValidatedAttachmentMetadata, clientID: ClientMessageID,
        assetID: AssetID, uploadedURL: URL, step: AttachmentStep?
    ) async throws -> Message {
        let clientTempID = clientID.rawValue
        let attachment = OutgoingAttachmentBody(
            url: uploadedURL.absoluteString,
            type: metadata.kind.wireType,
            caption: metadata.caption.isEmpty ? nil : metadata.caption,
            name: metadata.fileName,
            size: metadata.byteCount,
            width: metadata.width,
            height: metadata.height,
            duration: metadata.durationSeconds,
            waveformSamples: metadata.waveformSamples.isEmpty
                ? nil : metadata.waveformSamples,
            captionPlacement: metadata.captionPlacement.rawValue,
            isVideoCircle: metadata.kind == .videoNote ? true : nil,
            videoCircle: metadata.kind == .videoNote ? true : nil,
            shape: metadata.kind == .videoNote ? "circle" : nil
        )
        let body = OutgoingMediaMessageBody(
            chatID: context.chatID.rawValue,
            text: metadata.caption.isEmpty ? nil : metadata.caption,
            attachments: [attachment],
            isVoice: metadata.kind == .voice,
            clientTempID: clientTempID
        )
        let encoded: Data
        do {
            let encoder = NexusJSON.encoder()
            encoder.outputFormatting.insert(.sortedKeys)
            encoded = try encoder.encode(body)
        } catch {
            throw NexusError.invalidInput(
                field: "attachment",
                message: "Не удалось подготовить вложение"
            )
        }
        try Task.checkCancellation()
        if let step, !(try await step.session.claimMessage(step.decision.attempt)) { throw NexusError.transport }
        let messageResponse = try await client.send(
            APIRequest(
                method: .post,
                path: "/messages/",
                headers: [
                    "Content-Type": "application/json",
                    "Idempotency-Key": clientTempID,
                ],
                body: encoded,
                allowsAuthenticationRetry: step == nil,
                expectedAccountID: context.accountID,
                requiresCurrentCredentialOnResponse: true
            )
        )
        try await requireAttachmentSuccess(messageResponse, step: step, upload: false)
        let message = try LegacyMessageCodec.decodeAttachmentReceipt(messageResponse.body, context: context,
            client: clientID, mediaBaseURL: mediaBaseURL, sent: metadata.mediaAttachment(assetID: assetID, remoteURL: uploadedURL),
            caption: metadata.caption, window: false)
        if let step {
            guard let server = message.messageID, UUID(uuidString: server.rawValue) != nil else { throw NexusError.decoding }
            if !LegacyMessageCodec.hasOwnedReceiptIdentity(messageResponse.body, context: context, client: clientID) {
                // Older responses omit request fields. Corroborate that sparse acknowledgement against the
                // stable client lookup and exact owned projection before releasing the staged resource.
                guard try await step.session.reconcile(step.decision.attempt),
                      let projected = try await recoveredAttachment(context: context, clientID: clientID,
                        metadata: metadata, assetID: assetID, url: uploadedURL, attempt: step.decision.attempt,
                        expectedServer: server) else { throw NexusError.transport }
                return projected
            }
        }
        return message
    }

    private func requireAttachmentSuccess(_ response: HTTPResponse, step: AttachmentStep?, upload: Bool) async throws {
        if let step, response.statusCode == 401 || response.statusCode == 429 {
            try await step.session.refused(step.decision.attempt, upload: upload, status: response.statusCode)
        }
        try response.requireSuccess()
    }

    private func decodeUploadedURL(_ body: Data) throws -> URL {
        struct Receipt: Decodable { let url: String }
        let raw: String
        do {
            raw = try NexusJSON.decoder().decode(Receipt.self, from: body).url
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            throw NexusError.decoding
        }
        return try absoluteUploadURL(raw)
    }

    private func absoluteUploadURL(_ raw: String) throws -> URL {
        guard !raw.isEmpty else { throw NexusError.decoding }
        let candidate: URL?
        if let absolute = URL(string: raw), absolute.scheme != nil {
            candidate = absolute
        } else if let mediaBaseURL {
            candidate = URL(string: raw, relativeTo: mediaBaseURL)?.absoluteURL
        } else {
            candidate = nil
        }
        guard let candidate,
              ["http", "https"].contains(candidate.scheme?.lowercased() ?? ""),
              candidate.host != nil,
              candidate.user == nil,
              candidate.password == nil
        else { throw NexusError.decoding }
        return candidate
    }

    private func pathSegment(
        _ value: String,
        field: String = "chat_id"
    ) throws -> String {
        let value = try nonempty(value, field: field)
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        guard let encoded = value.addingPercentEncoding(
            withAllowedCharacters: allowed
        ) else {
            throw NexusError.invalidInput(
                field: field,
                message: "Некорректный идентификатор"
            )
        }
        return encoded
    }

    private func nonempty(_ value: String, field: String) throws -> String {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw NexusError.invalidInput(
                field: field,
                message: "Обязательное поле отсутствует"
            )
        }
        return value
    }

    private func normalizedReaction(_ value: String) throws -> String {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.unicodeScalars.count <= 50 else {
            throw NexusError.invalidInput(
                field: "reaction",
                message: "Выберите реакцию"
            )
        }
        return value
    }

    private func validatedClientTempID(_ value: String) throws -> String {
        let bytes = value.utf8
        guard !bytes.isEmpty, bytes.count <= 120,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else {
            throw NexusError.invalidInput(
                field: "client_temp_id",
                message: "Некорректный идентификатор операции"
            )
        }
        return value
    }

    private var commitReconciler: LiveMessageCommitReconciler {
        LiveMessageCommitReconciler(
            client: client,
            mediaBaseURL: mediaBaseURL
        )
    }

    /// Stable for every transport/auth replay of one APIRequest. A deliberate
    /// later user action receives a fresh identity and therefore cannot alias
    /// a different mutation payload at the backend journal.
    private func mutationOperationID() -> String {
        UUID().uuidString.lowercased()
    }

    private func requireStatus(
        _ response: HTTPResponse,
        allowed: Set<Int>
    ) throws {
        guard allowed.contains(response.statusCode) else {
            if !response.isSuccess { throw response.mappedError() }
            throw NexusError.server(
                status: response.statusCode,
                code: "unexpected_status",
                message: "Unexpected success response"
            )
        }
    }
}

private struct OutgoingAttachmentBody: Encodable, Sendable {
    let url: String
    let type: String
    let caption: String?
    let name: String?
    let size: Int64?
    let width: Int?
    let height: Int?
    let duration: Int?
    let waveformSamples: [Double]?
    let captionPlacement: String
    let isVideoCircle: Bool?
    let videoCircle: Bool?
    let shape: String?
}

private struct OutgoingMediaMessageBody: Encodable, Sendable {
    let chatID: String
    let text: String?
    let attachments: [OutgoingAttachmentBody]
    let isVoice: Bool
    let clientTempID: String
}

struct MultipartFileBody: Sendable {
    private static let staleFileGrace: TimeInterval = 24 * 60 * 60

    let boundary: String
    let fileURL: URL
    let byteCount: Int64

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }
    var requestBody: APIRequestFileBody? {
        APIRequestFileBody(fileURL: fileURL, byteCount: byteCount)
    }

    func removeTemporaryFile() {
        Self.discardOwnedFile(fileURL)
    }

    init(
        fieldName: String,
        fileName: String,
        mimeType: String,
        fileURL: URL,
        expectedByteCount: Int64,
        expectedResourceSHA256: String? = nil,
        boundary: String = "NexusBoundary-\(UUID().uuidString)"
    ) throws {
        guard fileURL.isFileURL, expectedByteCount > 0,
              Self.validBoundary(boundary),
              Self.validDispositionName(fieldName),
              Self.validMIMEType(mimeType),
              Self.validFilename(fileName)
        else { throw MultipartFileBodyError.invalidFile }
        self.boundary = boundary

        var header = Data()
        header.appendUTF8("--\(boundary)\r\n")
        header.appendUTF8(
            "Content-Disposition: form-data; name=\"\(fieldName)\"; "
                + "filename=\"\(Self.quoted(fileName))\"\r\n"
        )
        header.appendUTF8("Content-Type: \(mimeType)\r\n\r\n")
        var footer = Data()
        footer.appendUTF8("\r\n--\(boundary)--\r\n")

        let sourceValues = try fileURL.resourceValues(forKeys: [
            .isRegularFileKey, .isReadableKey, .isSymbolicLinkKey, .fileSizeKey,
        ])
        guard sourceValues.isRegularFile == true,
              sourceValues.isReadable != false,
              sourceValues.isSymbolicLink != true,
              Int64(sourceValues.fileSize ?? 0) == expectedByteCount
        else { throw MultipartFileBodyError.invalidFile }
        let (headerAndFile, overflowA) = Int64(header.count)
            .addingReportingOverflow(expectedByteCount)
        let (bodyByteCount, overflowB) = headerAndFile
            .addingReportingOverflow(Int64(footer.count))
        guard !overflowA, !overflowB else {
            throw MultipartFileBodyError.invalidFile
        }
        let destination = try Self.ownedDirectory().appendingPathComponent(
            "multipart-\(UUID().uuidString.lowercased()).body"
        )
        guard FileManager.default.createFile(
            atPath: destination.path,
            contents: nil
        ) else { throw MultipartFileBodyError.invalidFile }
        do {
            #if os(iOS)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: destination.path
            )
            #endif
            let input = try FileHandle(forReadingFrom: fileURL)
            let output = try FileHandle(forWritingTo: destination)
            defer {
                try? input.close()
                try? output.close()
            }
            try output.write(contentsOf: header)
            var fileHash = expectedResourceSHA256.map { _ in SHA256() }
            var remaining = expectedByteCount
            while remaining > 0 {
                let requested = Int(min(Int64(256 * 1_024), remaining))
                guard let chunk = try input.read(upToCount: requested),
                      !chunk.isEmpty,
                      Int64(chunk.count) <= remaining
                else { throw MultipartFileBodyError.changedDuringRead }
                fileHash?.update(data: chunk)
                try output.write(contentsOf: chunk)
                remaining -= Int64(chunk.count)
            }
            if let extra = try input.read(upToCount: 1), !extra.isEmpty {
                throw MultipartFileBodyError.changedDuringRead
            }
            if let fileHash, let expectedResourceSHA256 {
                let actual = fileHash.finalize().map { String(format: "%02x", $0) }.joined()
                guard actual == expectedResourceSHA256 else { throw MultipartFileBodyError.resourceMismatch }
            }
            try output.write(contentsOf: footer)
            try output.synchronize()
            let values = try destination.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
            ])
            guard values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  Int64(values.fileSize ?? 0) == bodyByteCount
            else { throw MultipartFileBodyError.changedDuringRead }
            #if os(iOS)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: destination.path
            )
            #endif
        } catch {
            Self.discardOwnedFile(destination)
            throw error
        }
        self.fileURL = destination
        byteCount = bodyByteCount
    }

    private static func quoted(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func validBoundary(_ value: String) -> Bool {
        (16...70).contains(value.utf8.count)
            && value.utf8.allSatisfy {
                (0x30...0x39).contains($0)
                    || (0x41...0x5A).contains($0)
                    || (0x61...0x7A).contains($0)
                    || $0 == 0x2D
            }
    }

    private static func validDispositionName(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 70
            && value.utf8.allSatisfy {
                (0x30...0x39).contains($0)
                    || (0x41...0x5A).contains($0)
                    || (0x61...0x7A).contains($0)
                    || $0 == 0x2D
                    || $0 == 0x5F
            }
    }

    private static func validMIMEType(_ value: String) -> Bool {
        guard value.utf8.count <= 127 else { return false }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.utf8.allSatisfy {
                (0x30...0x39).contains($0)
                    || (0x41...0x5A).contains($0)
                    || (0x61...0x7A).contains($0)
                    || "!#$&^_.+-".utf8.contains($0)
            }
        }
    }

    private static func validFilename(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 255
            && !value.contains("/")
            && !value.contains("\\")
            && !value.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0)
            })
    }

    private static func ownedDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "NexusMessagingUploadBodies",
                isDirectory: true
            ).standardizedFileURL
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let values = try directory.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw MultipartFileBodyError.invalidFile
        }
        #if os(iOS)
        // Apply protection to the parent before `createFile` so multipart
        // bytes inherit Complete Protection during construction, not only
        // after the final size check.
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: directory.path
        )
        #endif
        cleanupStaleOwnedFiles(in: directory)
        return directory
    }

    private static func cleanupStaleOwnedFiles(in directory: URL) {
        let cutoff = Date().addingTimeInterval(-staleFileGrace)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .contentModificationDateKey,
            ],
            options: [.skipsHiddenFiles]
        ) else { return }
        for child in children {
            let file = child.standardizedFileURL
            let stem = file.deletingPathExtension().lastPathComponent
            guard file.deletingLastPathComponent() == directory,
                  stem.hasPrefix("multipart-"),
                  UUID(uuidString: String(stem.dropFirst(10))) != nil,
                  file.pathExtension == "body",
                  let values = try? file.resourceValues(forKeys: [
                      .isRegularFileKey,
                      .isSymbolicLinkKey,
                      .contentModificationDateKey,
                  ]),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true,
                  (values.contentModificationDate ?? .distantFuture) < cutoff,
                  file.resolvingSymlinksInPath().deletingLastPathComponent()
                      == directory.resolvingSymlinksInPath()
            else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func discardOwnedFile(_ source: URL) {
        guard source.isFileURL else { return }
        let file = source.standardizedFileURL
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "NexusMessagingUploadBodies",
                isDirectory: true
            ).standardizedFileURL
        let stem = file.deletingPathExtension().lastPathComponent
        guard file.deletingLastPathComponent() == directory,
              stem.hasPrefix("multipart-"),
              UUID(uuidString: String(stem.dropFirst(10))) != nil,
              file.pathExtension == "body",
              let directoryValues = try? directory.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey,
              ]),
              directoryValues.isDirectory == true,
              directoryValues.isSymbolicLink != true,
              let values = try? file.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey,
              ]),
              values.isRegularFile == true,
              values.isSymbolicLink != true,
              file.resolvingSymlinksInPath().deletingLastPathComponent()
                == directory.resolvingSymlinksInPath()
        else { return }
        try? FileManager.default.removeItem(at: file)
    }
}

private enum MultipartFileBodyError: Error {
    case resourceMismatch
    case invalidFile
    case changedDuringRead
}

private extension Data {
    mutating func appendUTF8(_ value: String) {
        append(contentsOf: value.utf8)
    }
}

enum LegacyMessageCodec {
    static func decodePage(
        _ data: Data,
        context: MessagingContext,
        limit: Int,
        mediaBaseURL: URL? = nil
    ) throws -> Page<Message> {
        let root = try json(data)
        let objects = try messageObjects(root)
        var messages = try objects.map {
            try decodeMessage(
                $0,
                context: context,
                fallbackClientID: nil,
                mediaBaseURL: mediaBaseURL
            )
        }
        messages.sort(by: messageOrder)
        let explicit = cursor(in: root)
        let fallback = messages.count >= limit
            ? messages.first?.messageID.map { PageCursor($0.rawValue) }
            : nil
        return Page(items: messages, next: explicit ?? fallback)
    }

    static func decodeRemotePage(
        _ data: Data,
        context: MessagingContext,
        limit: Int,
        mediaBaseURL: URL? = nil
    ) throws -> MessagingRemotePage {
        let root = try json(data)
        let objects = try messageObjects(root)
        let page = try decodePage(
            data,
            context: context,
            limit: limit,
            mediaBaseURL: mediaBaseURL
        )
        var actions: [MessageID: MessageActionMetadata] = [:]
        for rootObject in objects {
            let object = (rootObject["data"] as? [String: Any])
                ?? (rootObject["message"] as? [String: Any])
                ?? rootObject
            guard let rawID = string(
                object,
                ["id", "message_id", "messageId"]
            ) else { continue }
            let reactions = reactions(
                in: object,
                currentUserID: context.currentUserID
            )
            actions[MessageID(rawID)] = MessageActionMetadata(
                reactions: reactions,
                isPinned: boolean(object, ["is_pinned", "isPinned"]) == true,
                isForwarded: boolean(
                    object,
                    ["is_forwarded", "isForwarded"]
                ) == true,
                isProtected: isProtected(object),
                isEphemeral: isEphemeral(object),
                structuredContent: structuredContent(in: object)
            )
        }
        return MessagingRemotePage(page: page, actions: actions)
    }

    static func decodeForwardTargets(
        _ data: Data,
        context: MessagingContext,
        limit: Int
    ) throws -> [MessagingForwardTarget] {
        let root = try json(data)
        let objects = try chatObjects(root)
        var seen: Set<ChatID> = []
        var result: [MessagingForwardTarget] = []
        for raw in objects {
            let value = (raw["data"] as? [String: Any]) ?? raw
            guard let rawID = string(value, ["id", "chat_id", "chatId"]),
                  let title = boundedDisplayString(
                      value,
                      ["name", "title", "display_name", "displayName"],
                      maximumLength: 256
                  )
            else { continue }
            let chatID = ChatID(rawID)
            guard chatID != context.chatID, seen.insert(chatID).inserted else {
                continue
            }
            let kind = ChatKind(
                rawValue: string(value, ["type", "chat_type", "kind"])?
                    .lowercased() ?? ""
            ) ?? .unknown
            let role = ChatRole(
                rawValue: string(value, ["my_role", "myRole", "role"])?
                    .lowercased() ?? ""
            ) ?? .unknown
            let target = MessagingForwardTarget(
                accountID: context.accountID,
                chatID: chatID,
                title: title,
                kind: kind,
                role: role
            )
            guard target.isWritable else { continue }
            result.append(target)
            if result.count >= max(1, min(limit, 200)) { break }
        }
        return result
    }

    static func hasOwnedReceiptIdentity(_ data: Data, context: MessagingContext, client: ClientMessageID) -> Bool {
        (try? requireOwnTextReceipt(data, context: context, client: client)) != nil
    }

    static func requireOwnTextReceipt(
        _ data: Data, context: MessagingContext, client: ClientMessageID, window: Bool = false
    ) throws {
        let root = try json(data)
        let value: [String: Any]?
        if window {
            let rows = (root as? [String: Any])?["messages"] as? [[String: Any]]
            value = rows?.count == 1 ? rows?.first : nil
        } else {
            value = unwrapReceipt(root)
        }
        guard let value,
            let id = string(value, ["id", "message_id", "messageId"]), UUID(uuidString: id) != nil,
            string(value, ["chat_id", "chatId", "conversation_id"]) == context.chatID.rawValue,
            let clientID = string(value, ["client_message_id", "clientMessageId", "client_temp_id", "temp_id"]),
            clientID.utf8.elementsEqual(client.rawValue.utf8),
            ((value["sender"] as? [String: Any]).flatMap { string($0, ["id", "user_id"]) }
                ?? string(value, ["sender_id", "user_id", "from"])) == context.currentUserID.rawValue
        else { throw NexusError.decoding }
    }

    static func decodeAttachmentReceipt(
        _ data: Data, context: MessagingContext, client: ClientMessageID, mediaBaseURL: URL?,
        sent: MediaAttachment, caption: String, window: Bool
    ) throws -> Message {
        let root = try json(data)
        let object: [String: Any]
        if window {
            let rows = try messageObjects(root)
            guard rows.count == 1, let row = rows.first.flatMap(unwrapReceipt),
                  string(row, ["chat_id", "chatId", "conversation_id"]) != nil,
                  string(row, ["client_message_id", "clientMessageId", "client_temp_id", "temp_id"]) != nil
            else { throw NexusError.decoding }
            object = row
        } else {
            guard let row = unwrapReceipt(root) else { throw NexusError.decoding }
            object = row
        }
        // Direct POST receipts may omit request fields. Every supplied alias
        // must agree, including a flat sender alongside the nested sender.
        func check(_ row: [String: Any], _ keys: [String], _ expected: String) throws {
            for key in keys {
                guard let raw = row[key], !(raw is NSNull) else { continue }
                guard let value = scalarString(raw), value.utf8.elementsEqual(expected.utf8),
                      (raw as? String).map({ $0.utf8.elementsEqual(expected.utf8) }) ?? true
                else { throw NexusError.decoding }
            }
        }
        try check(object, ["chat_id", "chatId", "conversation_id"], context.chatID.rawValue)
        try check(object, ["client_message_id", "clientMessageId", "client_temp_id", "temp_id"], client.rawValue)
        try check(object, ["sender_id", "user_id", "from"], context.currentUserID.rawValue)
        if let raw = object["sender"], !(raw is NSNull) {
            guard let sender = raw as? [String: Any] else { throw NexusError.decoding }
            try check(sender, ["id", "user_id"], context.currentUserID.rawValue)
        }
        for key in ["is_mine", "isMine"] where object[key] != nil && !(object[key] is NSNull) {
            guard boolean(object, [key]) == true else { throw NexusError.decoding }
        }
        let envelope = object["content"] as? [String: Any]
        let declaresVoice = boolean(object, ["is_voice", "isVoice"]) == true
        guard !declaresVoice || sent.kind == .voice,
              object["content"] == nil || object["content"] is NSNull || envelope != nil
        else { throw NexusError.decoding }
        for container in [object, envelope].compactMap({ $0 }) {
            for key in ["type", "kind", "message_type"] {
                guard let raw = container[key], !(raw is NSNull) else { continue }
                guard let type = raw as? String else { throw NexusError.decoding }
                if type.lowercased() == "media" { continue }
                var declared = container
                declared["type"] = type
                guard let media = mediaAttachment(declared, identity: client.rawValue, mediaBaseURL: mediaBaseURL,
                                                  messageDeclaresVoice: declaresVoice, expectedFileKind: sent.kind),
                      MessagingAttachmentGuard.matchesSentKind(media.kind, sent: sent.kind)
                else { throw NexusError.decoding }
            }
        }
        var message = try decodeMessage(object, context: context, fallbackClientID: window ? nil : client,
                                        mediaBaseURL: mediaBaseURL, expectedFileKind: sent.kind)
        if !window, rawAttachmentItems(in: object, envelope: envelope) == nil {
            // The same authenticated POST may return identity and date alone,
            // or echo the caption. An explicit different content kind cannot
            // become an acknowledgement of our upload.
            let text = string(object, ["text", "body", "caption"])
                ?? envelope.flatMap { string($0, ["text", "body"]) }
            guard text == nil || text == caption, boolean(object, ["is_deleted"]) != true else { throw NexusError.decoding }
            message.content = .media(caption: caption.isEmpty ? nil : caption, attachments: [sent])
        }
        return try MessagingAttachmentGuard.validatedReceipt(message, context: context, clientID: client,
                                                            sent: sent, caption: caption)
    }

    static func decodeReceipt(
        _ data: Data,
        context: MessagingContext,
        fallbackClientMessageID: ClientMessageID,
        mediaBaseURL: URL? = nil
    ) throws -> Message {
        let root = try json(data)
        guard let object = unwrapReceipt(root) else {
            throw NexusError.decoding
        }
        return try decodeMessage(
            object,
            context: context,
            fallbackClientID: fallbackClientMessageID,
            mediaBaseURL: mediaBaseURL
        )
    }

    private static func json(_ data: Data) throws -> Any {
        do {
            return try JSONSerialization.jsonObject(
                with: data,
                options: [.fragmentsAllowed]
            )
        } catch { throw NexusError.decoding }
    }

    private static func messageObjects(_ value: Any) throws
        -> [[String: Any]]
    {
        if let array = value as? [Any] {
            return try array.map { item in
                guard let object = item as? [String: Any] else {
                    throw NexusError.decoding
                }
                return object
            }
        }
        guard let object = value as? [String: Any] else {
            throw NexusError.decoding
        }
        for key in ["messages", "items", "results"] {
            if let array = object[key] as? [Any] {
                return try messageObjects(array)
            }
        }
        if let data = object["data"] {
            return try messageObjects(data)
        }
        throw NexusError.decoding
    }

    private static func chatObjects(_ value: Any) throws -> [[String: Any]] {
        if let array = value as? [Any] {
            return array.compactMap { $0 as? [String: Any] }
        }
        guard let object = value as? [String: Any] else {
            throw NexusError.decoding
        }
        for key in ["chats", "items", "results"] {
            if let nested = object[key] { return try chatObjects(nested) }
        }
        if let nested = object["data"] { return try chatObjects(nested) }
        throw NexusError.decoding
    }

    private static func unwrapReceipt(_ value: Any) -> [String: Any]? {
        var current = value
        for _ in 0..<6 {
            guard let object = current as? [String: Any] else { return nil }
            var nested: Any?
            for key in ["message", "receipt", "result", "data"] {
                if object[key] is [String: Any] {
                    nested = object[key]
                    break
                }
            }
            guard let nested else { return object }
            current = nested
        }
        return current as? [String: Any]
    }

    private static func decodeMessage(
        _ root: [String: Any],
        context: MessagingContext,
        fallbackClientID: ClientMessageID?,
        mediaBaseURL: URL?, expectedFileKind: MediaKind? = nil
    ) throws -> Message {
        let value = (root["data"] as? [String: Any])
            ?? (root["message"] as? [String: Any]) ?? root
        let responseChatID = string(value, ["chat_id", "chatId", "conversation_id"])
            ?? context.chatID.rawValue
        guard responseChatID == context.chatID.rawValue else {
            throw NexusError.decoding
        }
        let serverID = string(value, ["id", "message_id", "messageId"])
            .map { MessageID($0) }
        let clientID = string(
            value,
            ["client_message_id", "clientMessageId", "client_temp_id", "temp_id"]
        ).map { ClientMessageID($0) } ?? fallbackClientID
            ?? serverID.map { ClientMessageID($0.rawValue) }
        guard let clientID else { throw NexusError.decoding }

        let sender = value["sender"] as? [String: Any]
        let senderRaw = sender.flatMap { string($0, ["id", "user_id"]) }
            ?? string(value, ["sender_id", "user_id", "from"])
            ?? (fallbackClientID == nil ? nil : context.currentUserID.rawValue)
        guard let senderRaw, !senderRaw.isEmpty else {
            throw NexusError.decoding
        }
        let senderID = UserID(senderRaw)
        let senderDisplayName = senderDisplayName(
            nestedSender: sender,
            message: value
        )
        let senderAvatarURL = senderAvatarURL(
            nestedSender: sender,
            message: value,
            mediaBaseURL: mediaBaseURL
        )
        guard let createdAt = date(
            value,
            ["created_at", "createdAt", "timestamp", "sent_at", "time", "date"]
        ) else { throw NexusError.decoding }

        let state = deliveryState(value)
        let content = content(
            value,
            state: state,
            identitySeed: clientID.rawValue,
            mediaBaseURL: mediaBaseURL, expectedFileKind: expectedFileKind
        )
        let sequence = integer(
            value,
            ["server_sequence", "serverSequence", "sequence"]
        )
        let version = integer(value, ["revision", "version"]) ?? 0
        let isOutgoing = boolean(value, ["is_mine", "isMine"])
            ?? (senderID == context.currentUserID)
        let replyID = string(
            value,
            ["reply_to_message_id", "reply_to_id", "replyToMessageId"]
        ).map { MessageID($0) } ?? scalarString(value["reply_to"])
            .map { MessageID($0) }
        let threadID = string(
            value,
            ["thread_root_message_id", "threadRootMessageId"]
        ).map { MessageID($0) }
        let explicitEditedAt = date(value, ["edited_at", "editedAt"])
        let editedAt: Date?
        if let explicitEditedAt {
            editedAt = explicitEditedAt
        } else if boolean(value, ["is_edited", "isEdited"]) == true {
            // `updated_at` is present on ordinary server records as well, so it
            // is only an edit timestamp when the backend explicitly marks the
            // message as edited. The creation date is a truthful marker for an
            // explicitly edited legacy record that omitted both edit dates.
            editedAt = date(value, ["updated_at", "updatedAt"]) ?? createdAt
        } else {
            editedAt = nil
        }

        return Message(
            accountID: context.accountID,
            chatID: context.chatID,
            messageID: serverID,
            clientMessageID: clientID,
            senderID: senderID,
            senderDisplayName: senderDisplayName,
            senderAvatarURL: senderAvatarURL,
            content: content,
            createdAt: createdAt,
            editedAt: editedAt,
            sequence: sequence,
            version: version,
            deliveryState: state,
            replyToMessageID: replyID,
            threadRootID: threadID,
            isOutgoing: isOutgoing
        )
    }

    /// Legacy production payloads used both a nested `sender` document and
    /// flat aliases. Keep the snapshot bounded and reject control characters
    /// before it reaches the durable message projection.
    private static func senderDisplayName(
        nestedSender: [String: Any]?,
        message: [String: Any]
    ) -> String? {
        if let nestedSender,
           let value = boundedDisplayString(
               nestedSender,
               [
                   "display_name", "displayName", "name", "full_name",
                   "fullName", "username",
               ],
               maximumLength: 256
           )
        {
            return value
        }
        return boundedDisplayString(
            message,
            [
                "sender_display_name", "senderDisplayName", "sender_name",
                "senderName", "author_display_name", "authorDisplayName",
                "author_name", "authorName", "display_name", "displayName",
            ],
            maximumLength: 256
        )
    }

    /// Resolves relative legacy avatar paths against the configured media
    /// origin while rejecting oversized, credential-bearing and non-HTTP(S)
    /// values. A rejected avatar does not invalidate the message itself.
    private static func senderAvatarURL(
        nestedSender: [String: Any]?,
        message: [String: Any],
        mediaBaseURL: URL?
    ) -> URL? {
        let nested = nestedSender.flatMap {
            boundedDisplayString(
                $0,
                [
                    "avatar_url", "avatarUrl", "photo_url", "photoUrl",
                    "image_url", "imageUrl", "avatar",
                ],
                maximumLength: 2_048
            )
        }
        let flat = boundedDisplayString(
            message,
            [
                "sender_avatar_url", "senderAvatarUrl", "senderAvatarURL",
                "sender_avatar", "senderAvatar", "sender_photo_url",
                "senderPhotoUrl", "author_avatar_url", "authorAvatarUrl",
                "authorAvatarURL", "avatar_url", "avatarUrl",
            ],
            maximumLength: 2_048
        )
        guard let raw = nested ?? flat, raw.utf8.count <= 2_048 else {
            return nil
        }
        return safeMediaURL(raw, relativeTo: mediaBaseURL)
    }

    private static func content(
        _ value: [String: Any],
        state: MessageDeliveryState,
        identitySeed: String,
        mediaBaseURL: URL?, expectedFileKind: MediaKind?
    ) -> MessageContent {
        if state == .deleted || boolean(value, ["is_deleted"]) == true {
            return .deleted
        }
        let envelope = value["content"] as? [String: Any]
        let type = envelope.flatMap { string($0, ["type", "kind"]) }
            ?? string(value, ["type", "message_type", "kind"])
        let text = string(value, ["text", "body", "caption"])
            ?? envelope.flatMap { string($0, ["text", "body"]) }
        if type?.lowercased() == "system" {
            return .system(text ?? "")
        }
        let rawAttachments = rawAttachmentItems(in: value, envelope: envelope)
        if let rawAttachments, !rawAttachments.isEmpty {
            let messageDeclaresVoice = rawAttachments.count == 1
                && boolean(value, ["is_voice", "isVoice"]) == true
            var attachments: [MediaAttachment] = []
            for (index, raw) in rawAttachments.enumerated() {
                guard let object = raw as? [String: Any],
                      let attachment = mediaAttachment(
                          object,
                          identity: "\(identitySeed)-\(index)",
                          mediaBaseURL: mediaBaseURL,
                          messageDeclaresVoice: messageDeclaresVoice, expectedFileKind: expectedFileKind
                      )
                else { return .unsupported(type: type ?? "media") }
                attachments.append(attachment)
            }
            return .media(
                caption: text?.isEmpty == false ? text : nil,
                attachments: attachments
            )
        }
        let unsupported = ["location", "poll", "checklist", "contact", "media"]
        if let normalized = type?.lowercased(), unsupported.contains(normalized) {
            return .unsupported(type: normalized)
        }
        if let text, !text.isEmpty { return .text(text) }
        return .unsupported(type: type ?? "unknown")
    }

    /// Normalizes the attachment container aliases shipped by the legacy
    /// backend while leaving the attachment document itself under the same
    /// strict parser as the canonical `attachments` array. Scalar aliases are
    /// returned as malformed items so they fail closed instead of being
    /// treated as URLs or fabricated media records.
    private static func rawAttachmentItems(
        in value: [String: Any],
        envelope: [String: Any]?
    ) -> [Any]? {
        for container in [value, envelope].compactMap({ $0 }) {
            for key in ["attachments", "attachment", "files", "media"] {
                guard let raw = container[key], !(raw is NSNull) else {
                    continue
                }
                if let items = raw as? [Any] {
                    if items.isEmpty { continue }
                    return items
                }
                if let item = raw as? [String: Any] {
                    return [item]
                }
                return [raw]
            }
        }
        return nil
    }

    private static func mediaAttachment(
        _ value: [String: Any],
        identity: String,
        mediaBaseURL: URL?,
        messageDeclaresVoice: Bool = false, expectedFileKind: MediaKind? = nil
    ) -> MediaAttachment? {
        let rawType = string(value, ["type", "media_type", "mediaType"])?
            .lowercased()
        let mime = string(
            value,
            ["mime", "mime_type", "mimeType", "content_type", "contentType"]
        )?.lowercased()
        let isVideoNote = boolean(
            value,
            ["is_video_circle", "video_circle", "isVideoCircle", "videoCircle"]
        ) == true || string(value, ["shape"])?.lowercased() == "circle"
        let kind: MediaKind
        switch rawType {
        case "image", "photo": kind = .photo
        case "gif", "animation": kind = .gif
        case "sticker": kind = .sticker
        case "video_circle", "video_round", "round_video", "video_note":
            kind = .videoNote
        case "video": kind = isVideoNote ? .videoNote : .video
        case "voice": kind = .voice
        case "audio": kind = messageDeclaresVoice ? .voice : .audio
        case "file", "document":
            if expectedFileKind == .document && !messageDeclaresVoice {
                kind = .document
            } else if messageDeclaresVoice,
               mime == nil || mime?.hasPrefix("audio/") == true
            {
                kind = .voice
            } else if mime?.hasPrefix("image/") == true {
                kind = .photo
            } else if mime?.hasPrefix("video/") == true {
                kind = isVideoNote ? .videoNote : .video
            } else if mime?.hasPrefix("audio/") == true {
                kind = .audio
            } else {
                kind = .document
            }
        case nil:
            if messageDeclaresVoice,
               mime == nil || mime?.hasPrefix("audio/") == true
            {
                kind = .voice
            } else if mime?.hasPrefix("image/") == true {
                kind = .photo
            } else if mime?.hasPrefix("video/") == true {
                kind = isVideoNote ? .videoNote : .video
            } else if mime?.hasPrefix("audio/") == true {
                kind = .audio
            } else {
                return nil
            }
        default:
            // Location/contact/poll/checklist and newer structured schemas
            // cannot be represented safely as generic file media.
            return nil
        }
        let provider = string(value, ["provider", "source"])?.lowercased()
        let attribution = boundedDisplayString(
            value,
            ["attribution"],
            maximumLength: 256
        )
        let document: MediaDocument? = (
            value["document"] as? [String: Any]
        ).flatMap {
            guard let mediaBaseURL else { return nil }
            return MediaDocumentWireCodec.decode(
                object: $0,
                relativeTo: mediaBaseURL
            )
        }
        let documentID = string(
            value,
            ["document_id", "documentId"]
        ) ?? document?.id
        let documentRevision = integer(
            value,
            ["document_revision", "documentRevision"]
        ) ?? document?.revision
        let rawURL = string(
            value,
            ["url", "image_url", "imageUrl", "legacy_url", "legacyUrl"]
        )
        let rawPlayback = string(
            value,
            ["playback_url", "playbackUrl"]
        )
        let rawThumbnail = string(
            value,
            [
                "poster_url", "posterUrl", "thumbnail", "thumb_url",
                "thumbUrl", "preview_url", "previewUrl",
            ]
        )
        let documentCanPlay = document?.isReady == true
        let documentPrimary = documentCanPlay ? document?.primary?.url : nil
        let documentPoster = documentCanPlay
            ? document?.variant(role: "poster")?.url : nil
        let isSpecialMedia = kind == .gif || kind == .sticker
        let legacyURL = rawURL.flatMap {
            isSpecialMedia
                ? trustedSpecialMediaURL(
                    $0,
                    provider: provider,
                    relativeTo: mediaBaseURL
                )
                : safeMediaURL($0, relativeTo: mediaBaseURL)
        }
        let declaredPlaybackURL = rawPlayback.flatMap {
            trustedSpecialMediaURL(
                $0,
                provider: provider,
                relativeTo: mediaBaseURL
            )
        }
        let declaredPosterURL = rawThumbnail.flatMap {
            isSpecialMedia
                ? trustedSpecialMediaURL(
                    $0,
                    provider: provider,
                    relativeTo: mediaBaseURL
                )
                : safeMediaURL($0, relativeTo: mediaBaseURL)
        }
        let documentIsTerminal = ["deleted", "rejected"].contains(
            document?.status.lowercased() ?? ""
        )
        let playbackURL = documentIsTerminal
            ? nil : (documentPrimary ?? declaredPlaybackURL ?? legacyURL)
        let posterURL = documentIsTerminal
            ? nil : (documentPoster ?? declaredPosterURL)
        let remoteURL = isSpecialMedia ? playbackURL : legacyURL
        let thumbnailURL = isSpecialMedia ? posterURL : declaredPosterURL
        let assetIdentity = string(
            value,
            ["asset_id", "assetId", "id"]
        ) ?? documentID ?? rawURL ?? identity
        let rawSize = integer(
            value,
            ["size_bytes", "sizeBytes", "size", "file_size", "fileSize"]
        ) ?? document?.primary?.byteSize
        let rawDurationMilliseconds = integer(
            value,
            ["duration_ms", "durationMs"]
        ) ?? document?.durationMilliseconds
            ?? document?.primary?.durationMilliseconds
        let rawDurationSeconds = integer(
            value,
            ["duration", "duration_seconds"]
        )
        let duration: Duration? = rawDurationMilliseconds.flatMap { value in
            value > 0 ? Duration.milliseconds(value) : nil
        } ?? rawDurationSeconds.flatMap { value in
            value > 0 ? Duration.seconds(value) : nil
        }
        return MediaAttachment(
            assetID: AssetID(assetIdentity),
            kind: kind,
            remoteURL: remoteURL,
            thumbnailURL: thumbnailURL,
            fileName: string(
                value,
                ["name", "file_name", "filename", "original_name"]
            ),
            mimeType: mime,
            byteCount: rawSize.flatMap { $0 >= 0 ? $0 : nil },
            duration: duration,
            waveformSamples: kind == .voice
                ? waveformSamples(in: value) : [],
            isProtected: boolean(
                value,
                ["protected", "protect_content", "encrypted"]
            ) == true,
            isViewOnce: boolean(
                value,
                ["view_once", "viewOnce", "is_once", "isOnce"]
            ) == true,
            provider: provider,
            attribution: attribution,
            documentID: documentID,
            documentRevision: documentRevision,
            document: document,
            playbackURL: playbackURL,
            posterURL: posterURL,
            legacyURL: legacyURL,
            delivery: string(value, ["delivery"])
        )
    }

    private static func trustedSpecialMediaURL(
        _ raw: String,
        provider: String?,
        relativeTo mediaBaseURL: URL?
    ) -> URL? {
        if provider == "klipy" {
            return try? KlipyMediaURLPolicy.resolve(raw)
        }
        // Tenor survives as an additive legacy value only. Safely decode old
        // messages without granting it the strict KLIPY external-host
        // exception or treating the provider URL as an identity.
        if provider == "tenor" {
            return safeMediaURL(raw, relativeTo: mediaBaseURL)
        }
        guard let mediaBaseURL else { return nil }
        return try? OrdinaryMediaURLPolicy.resolve(
            raw,
            relativeTo: mediaBaseURL
        )
    }

    private static func safeMediaURL(
        _ raw: String,
        relativeTo baseURL: URL?
    ) -> URL? {
        let candidate: URL?
        if let absolute = URL(string: raw), absolute.scheme != nil {
            candidate = absolute
        } else if let baseURL {
            candidate = URL(string: raw, relativeTo: baseURL)?.absoluteURL
        } else {
            candidate = nil
        }
        guard let candidate,
              ["http", "https"].contains(candidate.scheme?.lowercased() ?? ""),
              candidate.host != nil,
              candidate.user == nil,
              candidate.password == nil
        else { return nil }
        return candidate
    }

    private static func reactions(
        in value: [String: Any],
        currentUserID: UserID
    ) -> [MessageReaction] {
        guard let raw = value["reactions"] as? [Any] else { return [] }
        var result: [MessageReaction] = []
        for item in raw {
            guard let object = item as? [String: Any],
                  let emoji = string(object, ["emoji"])
            else { continue }
            let count = max(0, Int(integer(object, ["count"]) ?? 0))
            let userIDs = (object["user_ids"] as? [Any])?.compactMap {
                scalarString($0)
            } ?? []
            let isMine = boolean(object, ["is_mine", "isMine"]) == true
                || userIDs.contains(currentUserID.rawValue)
            guard count > 0 || isMine else { continue }
            result.append(MessageReaction(
                emoji: emoji,
                count: max(count, isMine ? 1 : 0),
                isMine: isMine
            ))
        }
        return result.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.emoji < rhs.emoji
        }
    }

    private static func structuredContent(
        in value: [String: Any]
    ) -> MessageStructuredContent? {
        let envelope = value["content"] as? [String: Any]
        let attachment = (value["attachments"] as? [Any])?.first
            as? [String: Any]
        let candidates = [envelope, attachment, value].compactMap { $0 }
        guard let document = candidates.first(where: { candidate in
            guard let type = string(candidate, ["type", "kind"])?
                .lowercased()
            else { return false }
            return [
                "contact", "location", "live_location", "poll", "checklist",
            ].contains(type)
        }), let type = string(document, ["type", "kind"])?.lowercased()
        else { return nil }

        switch type {
        case "contact":
            guard let displayName = boundedDisplayString(
                document,
                ["name", "displayName", "display_name"],
                maximumLength: 256
            ) else { return nil }
            let phones = boundedStringArray(
                document["phones"],
                maximumCount: 16,
                maximumLength: 128
            )
            let emails = boundedStringArray(
                document["emails"],
                maximumCount: 16,
                maximumLength: 320
            )
            guard !phones.isEmpty || !emails.isEmpty else { return nil }
            return .contact(MessageContactCard(
                displayName: displayName,
                phones: phones,
                emails: emails
            ))
        case "location", "live_location":
            guard let latitude = finiteDouble(document["latitude"]),
                  let longitude = finiteDouble(document["longitude"]),
                  (-90...90).contains(latitude),
                  (-180...180).contains(longitude)
            else { return nil }
            return .location(MessageLocationCard(
                name: boundedDisplayString(
                    document,
                    ["name", "title"],
                    maximumLength: 256
                ),
                address: boundedDisplayString(
                    document,
                    ["address"],
                    maximumLength: 512
                ),
                latitude: latitude,
                longitude: longitude,
                isLive: type == "live_location"
            ))
        case "poll":
            guard let question = boundedDisplayString(
                document,
                ["question", "title"],
                maximumLength: 512
            ) else { return nil }
            let options = boundedOptionArray(
                document["options"],
                maximumCount: 10,
                maximumLength: 256
            )
            guard options.count >= 2 else { return nil }
            return .poll(MessagePollCard(
                question: question,
                options: options,
                allowsMultipleAnswers: boolean(
                    document,
                    ["multiple_answers", "multipleAnswers"]
                ) == true,
                isAnonymous: boolean(document, ["anonymous"]) ?? true
            ))
        case "checklist":
            guard let title = boundedDisplayString(
                document,
                ["title", "name"],
                maximumLength: 512
            ), let rawItems = document["items"] as? [Any]
            else { return nil }
            var items: [MessageChecklistItem] = []
            for raw in rawItems.prefix(50) {
                let text: String?
                let completed: Bool
                if let object = raw as? [String: Any] {
                    text = boundedDisplayString(
                        object,
                        ["text", "title"],
                        maximumLength: 512
                    )
                    completed = boolean(
                        object,
                        ["completed", "is_completed", "isCompleted"]
                    ) == true
                } else {
                    text = boundedScalarString(raw, maximumLength: 512)
                    completed = false
                }
                if let text {
                    items.append(MessageChecklistItem(
                        text: text,
                        isCompleted: completed
                    ))
                }
            }
            guard !items.isEmpty else { return nil }
            return .checklist(MessageChecklistCard(title: title, items: items))
        default:
            return nil
        }
    }

    private static func isProtected(_ value: [String: Any]) -> Bool {
        if boolean(
            value,
            ["protected", "protect_content", "protected_content", "encrypted"]
        ) == true { return true }
        if let envelope = value["content"] as? [String: Any],
           boolean(
               envelope,
               ["protected", "protect_content", "protected_content", "encrypted"]
           ) == true
        { return true }
        let envelope = value["content"] as? [String: Any]
        return rawAttachmentItems(in: value, envelope: envelope)?.contains { raw in
            guard let item = raw as? [String: Any] else { return false }
            return boolean(
                item,
                ["protected", "protect_content", "protected_content", "encrypted"]
            ) == true
        } == true
    }

    private static func isEphemeral(_ value: [String: Any]) -> Bool {
        if boolean(
            value,
            ["is_ephemeral", "isEphemeral", "view_once", "viewOnce"]
        ) == true { return true }
        if (integer(value, ["ttl_seconds", "ttlSeconds"]) ?? 0) > 0 {
            return true
        }
        if value["ephemeral_media"] is [String: Any]
            || value["ephemeral_policy"] is [String: Any]
        { return true }
        let envelope = value["content"] as? [String: Any]
        return rawAttachmentItems(in: value, envelope: envelope)?.contains { raw in
            guard let item = raw as? [String: Any] else { return false }
            return boolean(
                item,
                ["view_once", "viewOnce", "is_once", "isOnce"]
            ) == true
        } == true
    }

    private static func boundedStringArray(
        _ value: Any?,
        maximumCount: Int,
        maximumLength: Int
    ) -> [String] {
        guard let values = value as? [Any] else { return [] }
        return values.prefix(maximumCount).compactMap {
            boundedScalarString($0, maximumLength: maximumLength)
        }
    }

    private static func boundedOptionArray(
        _ value: Any?,
        maximumCount: Int,
        maximumLength: Int
    ) -> [String] {
        guard let values = value as? [Any] else { return [] }
        return values.prefix(maximumCount).compactMap { raw in
            if let object = raw as? [String: Any] {
                return boundedDisplayString(
                    object,
                    ["text", "title", "label"],
                    maximumLength: maximumLength
                )
            }
            return boundedScalarString(raw, maximumLength: maximumLength)
        }
    }

    private static func boundedDisplayString(
        _ value: [String: Any],
        _ keys: [String],
        maximumLength: Int
    ) -> String? {
        for key in keys {
            if let result = boundedScalarString(
                value[key],
                maximumLength: maximumLength
            ) { return result }
        }
        return nil
    }

    private static func boundedScalarString(
        _ value: Any?,
        maximumLength: Int
    ) -> String? {
        guard let value, !(value is NSNull),
              value is String || value is NSNumber
        else { return nil }
        let result = String(describing: value)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty,
              result.unicodeScalars.count <= maximumLength,
              !result.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { return nil }
        return result
    }

    private static func finiteDouble(_ value: Any?) -> Double? {
        let result: Double?
        if let number = value as? NSNumber {
            result = number.doubleValue
        } else if let text = value as? String {
            result = Double(text)
        } else {
            result = nil
        }
        guard let result, result.isFinite else { return nil }
        return result
    }

    private static func scalarString(_ value: Any?) -> String? {
        guard let value, !(value is NSNull),
              value is String || value is NSNumber
        else { return nil }
        let result = String(describing: value)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty || result == "null" ? nil : result
    }

    private static func deliveryState(_ value: [String: Any])
        -> MessageDeliveryState
    {
        switch string(value, ["status", "delivery_state"])?.lowercased() {
        case "preparing": .preparing
        case "queued": .queued
        case "submitting", "sending": .submitting
        case "delivered": .delivered
        case "read", "seen": .read
        case "failed", "error": .failed
        case "deleted": .deleted
        default: .accepted
        }
    }

    private static func cursor(in value: Any) -> PageCursor? {
        guard let object = value as? [String: Any] else { return nil }
        if let value = string(object, ["next", "next_cursor", "nextCursor"]) {
            return PageCursor(value)
        }
        if let nested = object["data"] as? [String: Any],
           let value = string(nested, ["next", "next_cursor", "nextCursor"])
        {
            return PageCursor(value)
        }
        return nil
    }

    private static func string(
        _ value: [String: Any],
        _ keys: [String]
    ) -> String? {
        for key in keys {
            guard let raw = value[key], !(raw is NSNull) else { continue }
            let result = String(describing: raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !result.isEmpty, result != "null" { return result }
        }
        return nil
    }

    private static func integer(
        _ value: [String: Any],
        _ keys: [String]
    ) -> Int64? {
        for key in keys {
            if let number = value[key] as? NSNumber { return number.int64Value }
            if let text = value[key] as? String, let number = Int64(text) {
                return number
            }
        }
        return nil
    }

    private static func waveformSamples(
        in value: [String: Any]
    ) -> [Double] {
        for key in [
            "waveform", "waveform_samples", "waveformSamples", "amplitudes",
        ] {
            guard let raw = value[key] as? [Any] else { continue }
            let samples = raw.compactMap { item -> Double? in
                guard let number = item as? NSNumber,
                      CFGetTypeID(number) != CFBooleanGetTypeID()
                else {
                    return nil
                }
                return number.doubleValue
            }
            return MediaAttachment.normalizedWaveformSamples(samples)
        }
        return []
    }

    private static func boolean(
        _ value: [String: Any],
        _ keys: [String]
    ) -> Bool? {
        for key in keys {
            if let result = value[key] as? Bool { return result }
            if let number = value[key] as? NSNumber { return number.boolValue }
            if let text = value[key] as? String {
                if ["true", "1", "yes"].contains(text.lowercased()) { return true }
                if ["false", "0", "no"].contains(text.lowercased()) { return false }
            }
        }
        return nil
    }

    private static func date(
        _ value: [String: Any],
        _ keys: [String]
    ) -> Date? {
        for key in keys {
            if let seconds = value[key] as? NSNumber {
                return Date(timeIntervalSince1970: seconds.doubleValue)
            }
            guard let text = value[key] as? String else { continue }
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let result = fractional.date(from: text)
                ?? ISO8601DateFormatter().date(from: text)
            { return result }
        }
        return nil
    }

    private static func messageOrder(_ lhs: Message, _ rhs: Message) -> Bool {
        if let left = lhs.sequence, let right = rhs.sequence, left != right {
            return left < right
        }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id < rhs.id
    }
}
