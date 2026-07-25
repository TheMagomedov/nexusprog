import Foundation
import NexusCore
import NexusDomain
import NexusNetworking

public enum OrdinaryMediaResourceLimits {
    public static let refreshResponseBytes = 16 * 1_024
    public static let maximumURLCharacters = 4_096
    public static let maximumDocumentBytes: Int64 = 128 * 1_024 * 1_024
    public static let maximumPreparedDocumentCount = 8
    public static let maximumPreparedDocumentAggregateBytes: Int64 =
        256 * 1_024 * 1_024
}

public enum OrdinaryMediaResourceError: Error, Equatable, Sendable {
    case protectedResource
    case unsupportedResource
    case unsafeURL
    case invalidResponse
    case emptyDocument
    case documentTooLarge
}

/// Security boundary for ordinary (replayable) server media. Protected and
/// view-once capabilities deliberately use neither this policy nor this cache.
public enum OrdinaryMediaURLPolicy {
    private static let mediaPathMarkers = [
        "/files/media/",
        "/static/media/",
        "/static/gifs/",
        "/static/stickers/",
        "/api/files/media/",
        "/api/static/media/",
        "/api/static/gifs/",
        "/api/static/stickers/",
    ]

    public static func validate(_ url: URL) throws -> URL {
        let text = url.absoluteString
        guard !text.isEmpty,
              text.count <= OrdinaryMediaResourceLimits.maximumURLCharacters,
              !text.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              }),
              let components = URLComponents(
                  url: url,
                  resolvingAgainstBaseURL: false
              ),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              components.fragment == nil,
              let rawHost = components.host
        else { throw OrdinaryMediaResourceError.unsafeURL }

        let host = rawHost.lowercased()
        guard host == "nexus-corp.ru" || host.hasSuffix(".nexus-corp.ru")
        else { throw OrdinaryMediaResourceError.unsafeURL }

        let encodedPath = components.percentEncodedPath.lowercased()
        guard !encodedPath.contains("%2f"),
              !encodedPath.contains("%5c"),
              !encodedPath.contains("\\"),
              mediaPathMarkers.contains(where: {
                  components.path.contains($0)
              })
        else { throw OrdinaryMediaResourceError.unsafeURL }
        return url.absoluteURL
    }

    public static func resolve(
        _ rawValue: String,
        relativeTo mediaBaseURL: URL
    ) throws -> URL {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              value.count <= OrdinaryMediaResourceLimits.maximumURLCharacters,
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw OrdinaryMediaResourceError.unsafeURL }

        let candidate: URL?
        if let absolute = URL(string: value), absolute.scheme != nil {
            candidate = absolute
        } else {
            var origin = URLComponents(
                url: mediaBaseURL,
                resolvingAgainstBaseURL: false
            )
            origin?.path = ""
            origin?.query = nil
            origin?.fragment = nil
            candidate = origin?.url.flatMap {
                URL(string: value, relativeTo: $0)?.absoluteURL
            }
        }
        guard let candidate else {
            throw OrdinaryMediaResourceError.unsafeURL
        }
        return try validate(candidate)
    }

    public static func shouldRefresh(
        _ url: URL,
        now: Date = Date()
    ) -> Bool {
        guard (try? validate(url)) != nil,
              let components = URLComponents(
                  url: url,
                  resolvingAgainstBaseURL: false
              )
        else { return false }
        guard let raw = components.queryItems?.first(where: {
            $0.name == "expires"
        })?.value,
              let expires = TimeInterval(raw)
        else { return true }
        let remaining = expires - now.timeIntervalSince1970
        if remaining > 2 * 60 * 60 { return true }
        return remaining <= 5 * 60
    }
}

/// Validates the only local files that may leave the app through a share
/// sheet. This is intentionally narrower than a generic `file:` URL: the file
/// must be a regular, non-symlink child of an account session directory owned
/// by `OrdinaryMediaResourceService`.
public enum OrdinaryMediaLocalFilePolicy {
    public static func validateShareable(_ source: URL) throws -> URL {
        guard source.isFileURL else {
            throw OrdinaryMediaResourceError.unsafeURL
        }
        let url = source.standardizedFileURL
        let parent = url.deletingLastPathComponent()
        let root = FileManager.default.temporaryDirectory.standardizedFileURL
            .appendingPathComponent("NexusOrdinaryMedia", isDirectory: true)
            .standardizedFileURL
        guard parent.deletingLastPathComponent() == root,
              parent != root,
              url.resolvingSymlinksInPath().deletingLastPathComponent()
                == parent.resolvingSymlinksInPath()
        else { throw OrdinaryMediaResourceError.unsafeURL }
        let rootValues = try? root.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        let parentValues = try? parent.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey,
        ])
        let fileValues = try? url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey,
        ])
        guard rootValues?.isDirectory == true,
              rootValues?.isSymbolicLink != true,
              parentValues?.isDirectory == true,
              parentValues?.isSymbolicLink != true,
              fileValues?.isRegularFile == true,
              fileValues?.isSymbolicLink != true
        else { throw OrdinaryMediaResourceError.unsafeURL }
        return url
    }
}

public struct MediaDocumentDownload: Sendable {
    public let temporaryURL: URL
    public let finalURL: URL
    public let statusCode: Int
    public let expectedByteCount: Int64?

    public init(
        temporaryURL: URL,
        finalURL: URL,
        statusCode: Int,
        expectedByteCount: Int64? = nil
    ) {
        self.temporaryURL = temporaryURL
        self.finalURL = finalURL
        self.statusCode = statusCode
        self.expectedByteCount = expectedByteCount
    }
}

public protocol MediaDocumentDownloadTransport: Sendable {
    func download(
        from url: URL,
        maximumBytes: Int64
    ) async throws -> MediaDocumentDownload
}

public struct URLSessionMediaDocumentDownloadTransport:
    MediaDocumentDownloadTransport, @unchecked Sendable
{
    private let session: URLSession

    public init(session: URLSession = NexusURLSessionFactory.liveSession()) {
        self.session = session
    }

    public func download(
        from url: URL,
        maximumBytes: Int64
    ) async throws -> MediaDocumentDownload {
        // Foreground, user-initiated transfer only. A background URLSession or
        // resumable Range request would be unsafe to infer until the backend
        // defines signed-URL renewal, ETag/version and partial-file semantics.
        var request = URLRequest(
            url: try OrdinaryMediaURLPolicy.validate(url),
            cachePolicy: .reloadRevalidatingCacheData,
            timeoutInterval: 60
        )
        request.httpMethod = "GET"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let effectiveMaximumBytes = max(1, maximumBytes)
        let downloadDelegate = OrdinaryMediaDownloadDelegate(
            maximumBytes: effectiveMaximumBytes
        )
        let (temporaryURL, response): (URL, URLResponse)
        do {
            (temporaryURL, response) = try await session.download(
                for: request,
                delegate: downloadDelegate
            )
        } catch {
            // URLSession reports a task cancelled by the progress delegate as
            // URLError.cancelled. Preserve the actual security decision instead
            // of exposing it as a user cancellation.
            if downloadDelegate.limitExceeded {
                throw OrdinaryMediaResourceError.documentTooLarge
            }
            if error is CancellationError { throw NexusError.cancelled }
            if let urlError = error as? URLError {
                switch urlError.code {
                case .timedOut: throw NexusError.timeout
                case .cancelled: throw NexusError.cancelled
                default: throw NexusError.transport
                }
            }
            throw error
        }
        if downloadDelegate.limitExceeded {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw OrdinaryMediaResourceError.documentTooLarge
        }
        guard let http = response as? HTTPURLResponse,
              let finalURL = http.url
        else { throw NexusError.transport }
        _ = try OrdinaryMediaURLPolicy.validate(finalURL)
        let expected = response.expectedContentLength >= 0
            ? response.expectedContentLength : nil
        if let expected, expected > effectiveMaximumBytes {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw OrdinaryMediaResourceError.documentTooLarge
        }
        return MediaDocumentDownload(
            temporaryURL: temporaryURL,
            finalURL: finalURL,
            statusCode: http.statusCode,
            expectedByteCount: expected
        )
    }
}

/// Thread-safe, monotonic transfer limit used from URLSession delegate queues.
/// Kept internal so the cancellation decision can be tested deterministically
/// without performing an external network transfer.
final class OrdinaryMediaDownloadLimitController: @unchecked Sendable {
    private let lock = NSLock()
    private let maximumBytes: Int64
    private var exceeded = false

    init(maximumBytes: Int64) {
        self.maximumBytes = max(1, maximumBytes)
    }

    /// Returns true once the transfer has crossed its byte limit. The state is
    /// deliberately sticky so a racing completion cannot hide an earlier
    /// over-limit progress callback.
    func shouldCancel(totalBytesWritten: Int64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if totalBytesWritten > maximumBytes { exceeded = true }
        return exceeded
    }

    var limitExceeded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return exceeded
    }
}

private final class OrdinaryMediaDownloadDelegate:
    NSObject, URLSessionDownloadDelegate, @unchecked Sendable
{
    private let limitController: OrdinaryMediaDownloadLimitController

    init(maximumBytes: Int64) {
        limitController = OrdinaryMediaDownloadLimitController(
            maximumBytes: maximumBytes
        )
    }

    var limitExceeded: Bool { limitController.limitExceeded }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        _ = session
        _ = bytesWritten
        _ = totalBytesExpectedToWrite
        if limitController.shouldCancel(totalBytesWritten: totalBytesWritten) {
            downloadTask.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        _ = session
        _ = downloadTask
        _ = location
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        _ = session
        _ = task
        _ = response
        guard let url = request.url,
              (try? OrdinaryMediaURLPolicy.validate(url)) != nil
        else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// Shared account-scoped boundary for canonical document URL resolution and
/// app-owned document preparation. Production composes one actor per
/// conversation and injects that same instance into ordinary-message and
/// special-media paths, so refreshes coalesce by document identity.
public protocol OrdinaryMediaResourceResolving: Sendable {
    func freshResource(
        for attachment: MediaAttachment,
        accountID: AccountID,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution

    func prepareDocumentResource(
        _ attachment: MediaAttachment,
        accountID: AccountID
    ) async throws -> OrdinaryMediaResourceResolution

    func prepareShareableMediaResource(
        _ attachment: MediaAttachment,
        accountID: AccountID
    ) async throws -> OrdinaryMediaResourceResolution

    func purgePreparedDocuments(accountID: AccountID) async
}

public actor OrdinaryMediaResourceService: OrdinaryMediaResourceResolving {
    private struct PreparedDocument: Sendable {
        let url: URL
        let byteCount: Int64
    }

    private struct RefreshBody: Encodable, Sendable { let url: String }
    private struct RefreshPayload: Decodable, Sendable { let url: String? }
    private struct RefreshKey: Hashable, Sendable {
        let accountID: AccountID
        let url: URL
        let allowsTransientFallback: Bool
    }
    private struct DocumentRefreshKey: Hashable, Sendable {
        let accountID: AccountID
        let documentID: String
    }
    private struct DocumentRefresh {
        let id: UUID
        let task: Task<MediaDocument, Error>
    }

    private let client: any NexusHTTPClient
    private let mediaBaseURL: URL
    private let downloader: any MediaDocumentDownloadTransport
    private let now: @Sendable () -> Date
    private let maximumDocumentBytes: Int64
    private let maximumPreparedDocumentCount: Int
    private let maximumPreparedDocumentAggregateBytes: Int64
    private var refreshes: [RefreshKey: Task<URL, Error>] = [:]
    private var documentRefreshes:
        [DocumentRefreshKey: DocumentRefresh] = [:]
    private var preparedDocuments: [AccountID: [PreparedDocument]] = [:]
    private var accountDirectories: [AccountID: URL] = [:]
    private var accountGenerations: [AccountID: UInt64] = [:]

    public init(
        client: any NexusHTTPClient,
        mediaBaseURL: URL,
        downloader: any MediaDocumentDownloadTransport =
            URLSessionMediaDocumentDownloadTransport(),
        maximumDocumentBytes: Int64 =
            OrdinaryMediaResourceLimits.maximumDocumentBytes,
        maximumPreparedDocumentCount: Int =
            OrdinaryMediaResourceLimits.maximumPreparedDocumentCount,
        maximumPreparedDocumentAggregateBytes: Int64 =
            OrdinaryMediaResourceLimits.maximumPreparedDocumentAggregateBytes,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.client = client
        self.mediaBaseURL = mediaBaseURL
        self.downloader = downloader
        let maximumDocumentBytes = max(1, maximumDocumentBytes)
        self.maximumDocumentBytes = maximumDocumentBytes
        self.maximumPreparedDocumentCount = max(
            1,
            min(maximumPreparedDocumentCount, 64)
        )
        self.maximumPreparedDocumentAggregateBytes = max(
            maximumDocumentBytes,
            maximumPreparedDocumentAggregateBytes
        )
        self.now = now
    }

    public func freshURL(
        for attachment: MediaAttachment,
        accountID: AccountID,
        preferThumbnail: Bool = false,
        forceRefresh: Bool = false
    ) async throws -> URL {
        try await freshResource(
            for: attachment,
            accountID: accountID,
            preferThumbnail: preferThumbnail,
            forceRefresh: forceRefresh
        ).url
    }

    public func freshResource(
        for attachment: MediaAttachment,
        accountID: AccountID,
        preferThumbnail: Bool = false,
        forceRefresh: Bool = false
    ) async throws -> OrdinaryMediaResourceResolution {
        try await freshResource(
            for: attachment,
            accountID: accountID,
            preferThumbnail: preferThumbnail,
            forceRefresh: forceRefresh,
            allowsTransientFallback: true
        )
    }

    private func freshResource(
        for attachment: MediaAttachment,
        accountID: AccountID,
        preferThumbnail: Bool = false,
        forceRefresh: Bool = false,
        allowsTransientFallback: Bool
    ) async throws -> OrdinaryMediaResourceResolution {
        try requireOrdinary(attachment)
        let source = preferThumbnail
            ? attachment.posterURL ?? attachment.thumbnailURL
                ?? attachment.playbackURL ?? attachment.remoteURL
            : attachment.playbackURL ?? attachment.remoteURL
                ?? attachment.posterURL ?? attachment.thumbnailURL
        guard let source else {
            if let documentID = attachment.documentID {
                return try await refreshDocument(
                    documentID: documentID,
                    minimumRevision: attachment.documentRevision,
                    accountID: accountID,
                    preferPoster: preferThumbnail
                )
            }
            throw OrdinaryMediaResourceError.unsupportedResource
        }
        if attachment.isKlipyReference {
            // Provider media is a direct, unauthenticated reference. It never
            // enters the Nexus signed-URL refresh path or a persistent file
            // cache owned by this service.
            return OrdinaryMediaResourceResolution(
                url: try KlipyMediaURLPolicy.validate(source)
            )
        }
        let original = try OrdinaryMediaURLPolicy.validate(source)
        guard forceRefresh
                || OrdinaryMediaURLPolicy.shouldRefresh(original, now: now())
        else { return OrdinaryMediaResourceResolution(url: original) }

        if let documentID = attachment.documentID {
            return try await refreshDocument(
                documentID: documentID,
                minimumRevision: attachment.documentRevision,
                accountID: accountID,
                preferPoster: preferThumbnail
            )
        }

        let key = RefreshKey(
            accountID: accountID,
            url: original,
            allowsTransientFallback: allowsTransientFallback
        )
        if let current = refreshes[key] {
            return OrdinaryMediaResourceResolution(
                url: try await current.value
            )
        }
        let client = client
        let mediaBaseURL = mediaBaseURL
        let task = Task<URL, Error> {
            try Task.checkCancellation()
            let body = try NexusJSON.encoder().encode(
                RefreshBody(url: original.absoluteString)
            )
            let response: HTTPResponse
            do {
                response = try await client.send(APIRequest(
                    method: .post,
                    path: "/files/media-url/refresh",
                    headers: ["Content-Type": "application/json"],
                    body: body,
                    expectedAccountID: accountID,
                    timeout: .seconds(15)
                ))
            } catch let error as NexusError where error == .cancelled
                || error == .unauthenticated || error == .forbidden
            {
                throw error
            } catch is CancellationError {
                throw NexusError.cancelled
            } catch {
                if allowsTransientFallback { return original }
                throw error
            }
            if (400..<500).contains(response.statusCode) {
                // A forced refresh is the account/revocation gate before a
                // signed capability is consumed. Any client error is an
                // authoritative rejection: never reuse the old URL after it.
                throw response.mappedError()
            }
            guard response.isSuccess else {
                if allowsTransientFallback { return original }
                throw response.mappedError()
            }
            guard response.body.count
                    <= OrdinaryMediaResourceLimits.refreshResponseBytes,
                  let payload = try? NexusJSON.decoder().decode(
                      RefreshPayload.self,
                      from: response.body
                  ),
                  let refreshed = payload.url
            else {
                if allowsTransientFallback { return original }
                throw OrdinaryMediaResourceError.invalidResponse
            }
            do {
                return try OrdinaryMediaURLPolicy.resolve(
                    refreshed,
                    relativeTo: mediaBaseURL
                )
            } catch {
                if allowsTransientFallback { return original }
                throw error
            }
        }
        refreshes[key] = task
        defer { refreshes[key] = nil }
        return OrdinaryMediaResourceResolution(url: try await task.value)
    }

    private func refreshDocument(
        documentID: String,
        minimumRevision: Int64?,
        accountID: AccountID,
        preferPoster: Bool
    ) async throws -> OrdinaryMediaResourceResolution {
        let cleanID = documentID.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard cleanID == documentID,
              !cleanID.isEmpty,
              cleanID.utf8.count <= 256,
              !cleanID.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else { throw NexusError.decoding }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        guard let encodedID = cleanID.addingPercentEncoding(
            withAllowedCharacters: allowed
        ) else { throw NexusError.decoding }

        let key = DocumentRefreshKey(
            accountID: accountID,
            documentID: cleanID
        )
        let task: Task<MediaDocument, Error>
        let ownedRefreshID: UUID?
        if let current = documentRefreshes[key] {
            task = current.task
            ownedRefreshID = nil
        } else {
            let client = client
            let mediaBaseURL = mediaBaseURL
            let refreshID = UUID()
            task = Task<MediaDocument, Error> {
                try Task.checkCancellation()
                let response = try await client.send(APIRequest(
                    method: .get,
                    path: "/media/documents/\(encodedID)",
                    expectedAccountID: accountID,
                    timeout: .seconds(15)
                ))
                try response.requireSuccess()
                let document = try MediaDocumentWireCodec.decode(
                    response.body,
                    relativeTo: mediaBaseURL
                )
                guard document.id == cleanID, document.isReady else {
                    throw OrdinaryMediaResourceError.invalidResponse
                }
                return document
            }
            documentRefreshes[key] = DocumentRefresh(
                id: refreshID,
                task: task
            )
            ownedRefreshID = refreshID
        }
        defer {
            if let ownedRefreshID,
               documentRefreshes[key]?.id == ownedRefreshID
            {
                documentRefreshes[key] = nil
            }
        }
        let document = try await task.value
        try Task.checkCancellation()
        guard minimumRevision.map({ document.revision >= $0 }) ?? true else {
            throw OrdinaryMediaResourceError.invalidResponse
        }
        let file = preferPoster
            ? document.variant(role: "poster") ?? document.primary
            : document.primary ?? document.variant(role: "playback")
        guard let file else {
            throw OrdinaryMediaResourceError.unsupportedResource
        }
        return OrdinaryMediaResourceResolution(
            url: try OrdinaryMediaURLPolicy.validate(file.url),
            refreshedDocument: document
        )
    }

    public func prepareDocument(
        _ attachment: MediaAttachment,
        accountID: AccountID
    ) async throws -> URL {
        try await prepareDocumentResource(
            attachment,
            accountID: accountID
        ).url
    }

    public func prepareDocumentResource(
        _ attachment: MediaAttachment,
        accountID: AccountID
    ) async throws -> OrdinaryMediaResourceResolution {
        try requireOrdinary(attachment)
        guard attachment.kind == .document else {
            throw OrdinaryMediaResourceError.unsupportedResource
        }
        return try await prepareLocalCopyResource(
            attachment,
            accountID: accountID
        )
    }

    /// Produces an app-owned local copy suitable for `ShareLink`. Signed
    /// server capabilities must never be handed to another process. Protected
    /// and view-once media are rejected before refresh or download.
    public func prepareShareableMedia(
        _ attachment: MediaAttachment,
        accountID: AccountID
    ) async throws -> URL {
        try await prepareShareableMediaResource(
            attachment,
            accountID: accountID
        ).url
    }

    public func prepareShareableMediaResource(
        _ attachment: MediaAttachment,
        accountID: AccountID
    ) async throws -> OrdinaryMediaResourceResolution {
        try requireOrdinary(attachment)
        guard !attachment.isKlipyReference else {
            // KLIPY terms allow direct playback, not an app-managed full-media
            // copy or export into Photos/Files/share storage.
            throw OrdinaryMediaResourceError.unsupportedResource
        }
        switch attachment.kind {
        case .photo, .video, .voice, .audio, .videoNote, .document,
             .sticker, .gif:
            break
        case .contact, .location, .poll, .checklist, .unknown:
            throw OrdinaryMediaResourceError.unsupportedResource
        }
        return try await prepareLocalCopyResource(
            attachment,
            accountID: accountID
        )
    }

    private func prepareLocalCopyResource(
        _ attachment: MediaAttachment,
        accountID: AccountID
    ) async throws -> OrdinaryMediaResourceResolution {
        if let declaredByteCount = attachment.byteCount,
           declaredByteCount > maximumDocumentBytes
        {
            throw OrdinaryMediaResourceError.documentTooLarge
        }
        let generation = accountGenerations[accountID, default: 0]
        // A forced authenticated refresh is the account-ownership gate before
        // consuming the returned signed capability with URLSession.
        let source = try await freshResource(
            for: attachment,
            accountID: accountID,
            forceRefresh: true,
            allowsTransientFallback: false
        )
        let url = source.url
        try requireCurrent(accountID: accountID, generation: generation)
        let result = try await downloader.download(
            from: url,
            maximumBytes: maximumDocumentBytes
        )
        defer { try? FileManager.default.removeItem(at: result.temporaryURL) }
        try requireCurrent(accountID: accountID, generation: generation)
        guard (200..<300).contains(result.statusCode) else {
            throw NexusError.server(
                status: result.statusCode,
                code: nil,
                message: nil
            )
        }
        _ = try OrdinaryMediaURLPolicy.validate(result.finalURL)
        if let expected = result.expectedByteCount,
           expected > maximumDocumentBytes
        { throw OrdinaryMediaResourceError.documentTooLarge }
        let attributes = try FileManager.default.attributesOfItem(
            atPath: result.temporaryURL.path
        )
        let byteCount = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard byteCount > 0 else {
            throw OrdinaryMediaResourceError.emptyDocument
        }
        guard byteCount <= maximumDocumentBytes else {
            throw OrdinaryMediaResourceError.documentTooLarge
        }

        let directory = directory(for: accountID)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let destination = directory.appendingPathComponent(
            "\(UUID().uuidString)-\(safeFileName(attachment, url: url))",
            isDirectory: false
        )
        try FileManager.default.copyItem(
            at: result.temporaryURL,
            to: destination
        )
        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: destination.path
        )
        #endif
        registerPreparedDocument(
            destination,
            byteCount: byteCount,
            accountID: accountID
        )
        return OrdinaryMediaResourceResolution(
            url: try OrdinaryMediaLocalFilePolicy.validateShareable(
                destination
            ),
            refreshedDocument: source.refreshedDocument
        )
    }

    public func purgePreparedDocuments(accountID: AccountID) {
        accountGenerations[accountID, default: 0] &+= 1
        let refreshKeys = refreshes.keys.filter { $0.accountID == accountID }
        for key in refreshKeys {
            refreshes.removeValue(forKey: key)?.cancel()
        }
        let documentKeys = documentRefreshes.keys.filter {
            $0.accountID == accountID
        }
        for key in documentKeys {
            documentRefreshes.removeValue(forKey: key)?.task.cancel()
        }
        let files = preparedDocuments.removeValue(forKey: accountID) ?? []
        for file in files {
            try? FileManager.default.removeItem(at: file.url)
        }
        if let directory = accountDirectories.removeValue(forKey: accountID) {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func requireOrdinary(_ attachment: MediaAttachment) throws {
        guard !attachment.isProtected, !attachment.isViewOnce else {
            throw OrdinaryMediaResourceError.protectedResource
        }
    }

    /// Registration order provides deterministic FIFO eviction for this
    /// user-initiated session: the oldest prepared file is removed first until
    /// both the count and aggregate-byte budgets are satisfied.
    private func registerPreparedDocument(
        _ url: URL,
        byteCount: Int64,
        accountID: AccountID
    ) {
        var documents = preparedDocuments[accountID, default: []]
        documents.removeAll { document in
            guard FileManager.default.fileExists(atPath: document.url.path)
            else { return true }
            return false
        }
        documents.append(PreparedDocument(url: url, byteCount: byteCount))
        var aggregateBytes = documents.reduce(Int64.zero) {
            $0 + $1.byteCount
        }
        while documents.count > maximumPreparedDocumentCount
                || aggregateBytes > maximumPreparedDocumentAggregateBytes
        {
            let oldest = documents.removeFirst()
            aggregateBytes = max(0, aggregateBytes - oldest.byteCount)
            try? FileManager.default.removeItem(at: oldest.url)
        }
        preparedDocuments[accountID] = documents
    }

    private func safeFileName(_ attachment: MediaAttachment, url: URL) -> String {
        let candidate = attachment.fileName?.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let fallbackExtension = safeExtension(url.pathExtension)
        let fallback = fallbackExtension.isEmpty
            ? "document.bin" : "document.\(fallbackExtension)"
        let source = candidate?.isEmpty == false ? candidate! : fallback
        var result = source.unicodeScalars.map { scalar -> Character in
            let allowed = CharacterSet.alphanumerics
                .union(CharacterSet(charactersIn: "-_."))
            return allowed.contains(scalar) ? Character(String(scalar)) : "_"
        }
        while result.first == "." { result.removeFirst() }
        if result.isEmpty { return fallback }
        return String(result.prefix(80))
    }

    private func safeExtension(_ value: String) -> String {
        let lowered = value.lowercased()
        guard (1...8).contains(lowered.count),
              lowered.allSatisfy({
                  $0.isASCII && ($0.isLetter || $0.isNumber)
              })
        else { return "" }
        return lowered
    }

    private func directory(for accountID: AccountID) -> URL {
        if let current = accountDirectories[accountID] { return current }
        let value = FileManager.default.temporaryDirectory
            .appendingPathComponent("NexusOrdinaryMedia", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        accountDirectories[accountID] = value
        return value
    }

    private func requireCurrent(
        accountID: AccountID,
        generation: UInt64
    ) throws {
        try Task.checkCancellation()
        guard accountGenerations[accountID, default: 0] == generation else {
            throw NexusError.cancelled
        }
    }
}
