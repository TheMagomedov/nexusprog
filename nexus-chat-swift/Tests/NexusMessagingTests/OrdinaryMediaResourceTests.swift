import Foundation
import NexusCore
import NexusDomain
import NexusNetworking
import NexusPersistence
import Testing
@testable import NexusMessaging

@Suite("Ordinary media URL reliability", .serialized)
struct OrdinaryMediaResourceTests {
    private let accountID = AccountID("account-a")
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private let mediaBaseURL = URL(string: "https://api.nexus-corp.ru")!

    @Test("Refresh preserves the exact legacy POST contract and account gate")
    func exactRefreshRequest() async throws {
        let refreshed = "https://cdn.nexus-corp.ru/files/media/photo.jpg?expires=2000003600"
        let client = MediaRecordingHTTPClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"{"url":"\#(refreshed)"}"#.utf8)
        )])
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL,
            now: { Date(timeIntervalSince1970: 2_000_000_000) }
        )
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/photo.jpg?expires=2000000299"
        )!

        let result = try await service.freshURL(
            for: attachment(url: source),
            accountID: accountID
        )

        #expect(result.absoluteString == refreshed)
        let requests = await client.requests
        #expect(requests.count == 1)
        #expect(requests[0].method == .post)
        #expect(requests[0].path == "/files/media-url/refresh")
        #expect(requests[0].headers["Content-Type"] == "application/json")
        #expect(requests[0].expectedAccountID == accountID)
        #expect(requests[0].timeout == .seconds(15))
        let requestBody = try #require(requests[0].body)
        let object = try #require(
            JSONSerialization.jsonObject(with: requestBody)
                as? [String: String]
        )
        #expect(object == ["url": source.absoluteString])
    }

    @Test("Expiry policy matches the legacy five-minute and two-hour bounds")
    func expiryPolicy() {
        let base = "https://api.nexus-corp.ru/files/media/a.jpg"
        #expect(OrdinaryMediaURLPolicy.shouldRefresh(
            URL(string: base)!, now: now
        ))
        #expect(OrdinaryMediaURLPolicy.shouldRefresh(
            URL(string: "\(base)?expires=2000000300")!, now: now
        ))
        #expect(!OrdinaryMediaURLPolicy.shouldRefresh(
            URL(string: "\(base)?expires=2000000301")!, now: now
        ))
        #expect(!OrdinaryMediaURLPolicy.shouldRefresh(
            URL(string: "\(base)?expires=2000007199")!, now: now
        ))
        #expect(OrdinaryMediaURLPolicy.shouldRefresh(
            URL(string: "\(base)?expires=2000007201")!, now: now
        ))
        #expect(OrdinaryMediaURLPolicy.shouldRefresh(
            URL(string: "\(base)?expires=invalid")!, now: now
        ))
    }

    @Test("Only HTTPS Nexus ordinary-media capabilities pass the allowlist")
    func strictURLPolicy() throws {
        #expect(try OrdinaryMediaURLPolicy.validate(URL(
            string: "https://cdn.nexus-corp.ru/api/files/media/a.pdf?token=x"
        )!).host == "cdn.nexus-corp.ru")
        #expect(throws: OrdinaryMediaResourceError.unsafeURL) {
            try OrdinaryMediaURLPolicy.validate(URL(
                string: "http://api.nexus-corp.ru/files/media/a.pdf"
            )!)
        }
        #expect(throws: OrdinaryMediaResourceError.unsafeURL) {
            try OrdinaryMediaURLPolicy.validate(URL(
                string: "https://nexus-corp.ru.evil.test/files/media/a.pdf"
            )!)
        }
        #expect(throws: OrdinaryMediaResourceError.unsafeURL) {
            try OrdinaryMediaURLPolicy.validate(URL(
                string: "https://user:secret@api.nexus-corp.ru/files/media/a.pdf"
            )!)
        }
        #expect(throws: OrdinaryMediaResourceError.unsafeURL) {
            try OrdinaryMediaURLPolicy.validate(URL(
                string: "https://api.nexus-corp.ru/users/me"
            )!)
        }
        #expect(throws: OrdinaryMediaResourceError.unsafeURL) {
            try OrdinaryMediaURLPolicy.validate(URL(
                string: "https://api.nexus-corp.ru/files%2Fmedia/a.pdf"
            )!)
        }
    }

    @Test("Malicious or oversized refresh payload never replaces a safe URL")
    func boundedDecoderFailsSafe() async throws {
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/a.jpg"
        )!
        let malicious = MediaRecordingHTTPClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"{"url":"https://evil.test/files/media/a.jpg"}"#.utf8)
        )])
        let maliciousService = OrdinaryMediaResourceService(
            client: malicious,
            mediaBaseURL: mediaBaseURL,
            now: { Date(timeIntervalSince1970: 2_000_000_000) }
        )
        #expect(try await maliciousService.freshURL(
            for: attachment(url: source), accountID: accountID
        ) == source)

        let oversized = MediaRecordingHTTPClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(repeating: 0x20, count:
                OrdinaryMediaResourceLimits.refreshResponseBytes + 1)
        )])
        let oversizedService = OrdinaryMediaResourceService(
            client: oversized,
            mediaBaseURL: mediaBaseURL
        )
        #expect(try await oversizedService.freshURL(
            for: attachment(url: source), accountID: accountID
        ) == source)
    }

    @Test("Every media refresh 4xx fails closed instead of reusing the old URL")
    func clientRejectionFailsClosed() async {
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/revoked.pdf"
        )!
        let cases: [(status: Int, error: NexusError)] = [
            (400, .server(status: 400, code: nil, message: nil)),
            (401, .unauthenticated),
            (403, .forbidden),
            (404, .notFound),
            (409, .conflict(code: nil)),
            (410, .server(status: 410, code: nil, message: nil)),
            (422, .server(status: 422, code: nil, message: nil)),
            (429, .rateLimited(retryAfter: nil)),
        ]

        for testCase in cases {
            let client = MediaRecordingHTTPClient(responses: [HTTPResponse(
                statusCode: testCase.status,
                headers: [:],
                body: Data()
            )])
            let service = OrdinaryMediaResourceService(
                client: client,
                mediaBaseURL: mediaBaseURL
            )
            do {
                _ = try await service.freshURL(
                    for: attachment(url: source, kind: .document),
                    accountID: accountID,
                    forceRefresh: true
                )
                Issue.record(
                    "HTTP \(testCase.status) must not reuse a rejected URL"
                )
            } catch {
                #expect(error as? NexusError == testCase.error)
            }
        }
    }

    @Test("Document refresh returns the canonical projection with its URL")
    func documentRefreshCarriesCanonicalProjection() async throws {
        let playback = URL(
            string: "https://cdn.nexus-corp.ru/files/media/document-v2.mp4"
        )!
        let poster = URL(
            string: "https://cdn.nexus-corp.ru/files/media/document-v2.jpg"
        )!
        let response = mediaDocumentResponse(
            id: "media-document-1",
            revision: 2,
            playback: playback,
            poster: poster
        )
        let client = MediaRecordingHTTPClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: response
        )])
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL
        )
        let attachment = MediaAttachment(
            assetID: AssetID("asset-document-1"),
            kind: .gif,
            remoteURL: URL(
                string: "https://api.nexus-corp.ru/files/media/document-v1.mp4"
            ),
            documentID: "media-document-1",
            documentRevision: 1,
            playbackURL: URL(
                string: "https://api.nexus-corp.ru/files/media/document-v1.mp4"
            ),
            posterURL: URL(
                string: "https://api.nexus-corp.ru/files/media/document-v1.jpg"
            )
        )

        let result = try await service.freshResource(
            for: attachment,
            accountID: accountID,
            forceRefresh: true
        )

        #expect(result.url == playback)
        #expect(result.refreshedDocument?.id == "media-document-1")
        #expect(result.refreshedDocument?.revision == 2)
        #expect(
            result.refreshedDocument?.attributes["label"]
                == .string("canonical-v2")
        )
        #expect(result.refreshedDocument?.variant(role: "poster")?.url == poster)
        #expect(result.persistedMessage == nil)
        let request = try #require(await client.requests.first)
        #expect(request.method == .get)
        #expect(request.path == "/media/documents/media-document-1")
        #expect(request.expectedAccountID == accountID)
    }

    @Test("Concurrent poster and playback share one canonical document GET")
    func concurrentDocumentConsumersCoalesceByStableIdentity() async throws {
        let playback = URL(
            string: "https://cdn.nexus-corp.ru/files/media/shared-v2.mp4"
        )!
        let poster = URL(
            string: "https://cdn.nexus-corp.ru/files/media/shared-v2.jpg"
        )!
        let client = MediaRecordingHTTPClient(
            responses: [HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: mediaDocumentResponse(
                    id: "shared-document",
                    revision: 2,
                    playback: playback,
                    poster: poster
                )
            )],
            responseDelay: .milliseconds(50)
        )
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL
        )
        let playbackAttachment = MediaAttachment(
            assetID: AssetID("shared-playback"),
            kind: .gif,
            documentID: "shared-document",
            documentRevision: 1
        )
        let posterAttachment = MediaAttachment(
            assetID: AssetID("shared-poster"),
            kind: .gif,
            documentID: "shared-document",
            documentRevision: 2
        )

        async let playbackResult = service.freshResource(
            for: playbackAttachment,
            accountID: accountID,
            preferThumbnail: false,
            forceRefresh: true
        )
        async let posterResult = service.freshResource(
            for: posterAttachment,
            accountID: accountID,
            preferThumbnail: true,
            forceRefresh: true
        )
        let (resolvedPlayback, resolvedPoster) = try await (
            playbackResult,
            posterResult
        )

        #expect(resolvedPlayback.url == playback)
        #expect(resolvedPoster.url == poster)
        #expect(
            resolvedPlayback.refreshedDocument
                == resolvedPoster.refreshedDocument
        )
        #expect(resolvedPlayback.refreshedDocument?.revision == 2)
        #expect(await client.requests.count == 1)
    }

    @Test("Document refresh rejects a response for another stable identity")
    func documentRefreshIdentityMismatchFailsClosed() async {
        let playback = URL(
            string: "https://cdn.nexus-corp.ru/files/media/wrong.mp4"
        )!
        let poster = URL(
            string: "https://cdn.nexus-corp.ru/files/media/wrong.jpg"
        )!
        let client = MediaRecordingHTTPClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: mediaDocumentResponse(
                id: "different-document",
                revision: 2,
                playback: playback,
                poster: poster
            )
        )])
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL
        )
        let attachment = MediaAttachment(
            assetID: AssetID("identity-mismatch"),
            kind: .gif,
            documentID: "expected-document",
            documentRevision: 1
        )

        do {
            _ = try await service.freshResource(
                for: attachment,
                accountID: accountID,
                forceRefresh: true
            )
            Issue.record("A mismatched media document was accepted")
        } catch {
            #expect(
                error as? OrdinaryMediaResourceError == .invalidResponse
            )
        }
    }

    @Test("Transfer byte limit is exact and remains exceeded after cancellation")
    func progressiveDownloadLimitIsMonotonic() {
        let limit = OrdinaryMediaDownloadLimitController(maximumBytes: 32)

        #expect(!limit.shouldCancel(totalBytesWritten: 31))
        #expect(!limit.shouldCancel(totalBytesWritten: 32))
        #expect(limit.shouldCancel(totalBytesWritten: 33))
        #expect(limit.shouldCancel(totalBytesWritten: 1))
        #expect(limit.limitExceeded)
    }

    @Test("Protected and view-once attachments never reach refresh or download")
    func protectedPathsStayClosed() async {
        let client = MediaRecordingHTTPClient(responses: [])
        let downloader = MediaRecordingDownloader()
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL,
            downloader: downloader
        )
        let url = URL(
            string: "https://api.nexus-corp.ru/files/media/protected.pdf"
        )!
        for value in [
            attachment(url: url, kind: .document, protected: true),
            attachment(url: url, kind: .document, viewOnce: true),
        ] {
            do {
                _ = try await service.prepareDocument(
                    value,
                    accountID: accountID
                )
                Issue.record("Protected media must fail closed")
            } catch {
                #expect(error as? OrdinaryMediaResourceError
                    == .protectedResource)
            }
        }
        for value in [
            attachment(url: url, protected: true),
            attachment(url: url, viewOnce: true),
        ] {
            do {
                _ = try await service.prepareShareableMedia(
                    value,
                    accountID: accountID
                )
                Issue.record("Protected media must never be exported")
            } catch {
                #expect(error as? OrdinaryMediaResourceError
                    == .protectedResource)
            }
        }
        #expect(await client.requests.isEmpty)
        #expect(await downloader.requestedURLs.isEmpty)
    }

    @Test("Share/export never consumes an unverified stale capability")
    func shareRefreshFailureStaysClosed() async {
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/photo.jpg?token=old"
        )!
        let clients = [
            MediaRecordingHTTPClient(responses: []),
            MediaRecordingHTTPClient(responses: [HTTPResponse(
                statusCode: 503,
                headers: [:],
                body: Data()
            )]),
            MediaRecordingHTTPClient(responses: [HTTPResponse(
                statusCode: 200,
                headers: [:],
                body: Data(#"{"unexpected":true}"#.utf8)
            )]),
        ]

        for client in clients {
            let downloader = MediaRecordingDownloader()
            let service = OrdinaryMediaResourceService(
                client: client,
                mediaBaseURL: mediaBaseURL,
                downloader: downloader
            )
            do {
                _ = try await service.prepareShareableMedia(
                    attachment(url: source, name: "photo.jpg"),
                    accountID: accountID
                )
                Issue.record("Unverified stale capability was exported")
            } catch {
                // Any bounded transport/server/decoding failure is terminal
                // for export; no stale signed URL may reach the downloader.
            }
            #expect(await downloader.requestedURLs.isEmpty)
        }
    }

    @Test("Image sharing produces only a protected app-owned local copy")
    func safeImageSharePreparation() async throws {
        let fresh = URL(
            string: "https://cdn.nexus-corp.ru/files/media/fresh/photo.jpg?token=signed"
        )!
        let client = MediaRecordingHTTPClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"{"url":"\#(fresh.absoluteString)"}"#.utf8)
        )])
        let payload = Data("JPEG".utf8)
        let downloader = MediaRecordingDownloader(payload: payload)
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL,
            downloader: downloader,
            maximumDocumentBytes: 32
        )
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/photo.jpg?token=old"
        )!

        let local = try await service.prepareShareableMedia(
            attachment(url: source, name: "photo.jpg"),
            accountID: accountID
        )

        #expect(local.isFileURL)
        #expect(local != source)
        #expect(try OrdinaryMediaLocalFilePolicy.validateShareable(local)
            == local.standardizedFileURL)
        #expect(try Data(contentsOf: local) == payload)
        #expect(await downloader.requestedURLs == [fresh])
        #expect(await client.requests.count == 1)
        #expect(throws: OrdinaryMediaResourceError.unsafeURL) {
            try OrdinaryMediaLocalFilePolicy.validateShareable(source)
        }

        await service.purgePreparedDocuments(accountID: accountID)
        #expect(!FileManager.default.fileExists(atPath: local.path))
    }

    @Test("Document open forces refresh, bounds bytes and produces a safe temp file")
    func safeDocumentPreparation() async throws {
        let fresh = URL(
            string: "https://cdn.nexus-corp.ru/files/media/fresh/report.pdf?expires=2000003600"
        )!
        let client = MediaRecordingHTTPClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"{"url":"\#(fresh.absoluteString)"}"#.utf8)
        )])
        let downloader = MediaRecordingDownloader(payload: Data("PDF".utf8))
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL,
            downloader: downloader,
            maximumDocumentBytes: 32,
            now: { Date(timeIntervalSince1970: 2_000_000_000) }
        )
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/report.pdf?expires=2000003600"
        )!
        let result = try await service.prepareDocument(
            attachment(url: source, kind: .document, name: "../report?.pdf"),
            accountID: accountID
        )
        #expect(FileManager.default.fileExists(atPath: result.path))
        #expect(result.lastPathComponent.contains("..") == false)
        #expect(await downloader.requestedURLs == [fresh])
        #expect(await downloader.maximumByteCounts == [32])
        #expect(await client.requests.count == 1)

        await service.purgePreparedDocuments(accountID: accountID)
        #expect(!FileManager.default.fileExists(atPath: result.path))
    }

    @Test("Document bytes above the configured limit are rejected")
    func oversizedDocumentIsRejected() async {
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/large.pdf"
        )!
        let client = MediaRecordingHTTPClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"{"url":"\#(source.absoluteString)"}"#.utf8)
        )])
        let downloader = MediaRecordingDownloader(
            payload: Data(repeating: 0x41, count: 33)
        )
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL,
            downloader: downloader,
            maximumDocumentBytes: 32
        )
        do {
            _ = try await service.prepareDocument(
                attachment(url: source, kind: .document),
                accountID: accountID
            )
            Issue.record("Oversized document must fail closed")
        } catch {
            #expect(error as? OrdinaryMediaResourceError == .documentTooLarge)
        }
    }

    @Test("Prepared document count quota evicts the oldest file first")
    func preparedDocumentCountQuota() async throws {
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/quota.pdf"
        )!
        let response = HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"{"url":"\#(source.absoluteString)"}"#.utf8)
        )
        let client = MediaRecordingHTTPClient(
            responses: Array(repeating: response, count: 3)
        )
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL,
            downloader: MediaRecordingDownloader(payload: Data("file".utf8)),
            maximumDocumentBytes: 32,
            maximumPreparedDocumentCount: 2,
            maximumPreparedDocumentAggregateBytes: 100
        )

        var prepared: [URL] = []
        for index in 0..<3 {
            prepared.append(try await service.prepareDocument(
                attachment(
                    url: source,
                    kind: .document,
                    name: "count-\(index).pdf"
                ),
                accountID: accountID
            ))
        }

        #expect(!FileManager.default.fileExists(atPath: prepared[0].path))
        #expect(FileManager.default.fileExists(atPath: prepared[1].path))
        #expect(FileManager.default.fileExists(atPath: prepared[2].path))
        await service.purgePreparedDocuments(accountID: accountID)
    }

    @Test("Prepared document aggregate-byte quota evicts in FIFO order")
    func preparedDocumentAggregateQuota() async throws {
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/aggregate.pdf"
        )!
        let response = HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"{"url":"\#(source.absoluteString)"}"#.utf8)
        )
        let client = MediaRecordingHTTPClient(
            responses: Array(repeating: response, count: 3)
        )
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL,
            downloader: MediaRecordingDownloader(payload: Data("file".utf8)),
            maximumDocumentBytes: 5,
            maximumPreparedDocumentCount: 10,
            maximumPreparedDocumentAggregateBytes: 7
        )

        var prepared: [URL] = []
        for index in 0..<3 {
            prepared.append(try await service.prepareDocument(
                attachment(
                    url: source,
                    kind: .document,
                    name: "aggregate-\(index).pdf"
                ),
                accountID: accountID
            ))
        }

        #expect(!FileManager.default.fileExists(atPath: prepared[0].path))
        #expect(!FileManager.default.fileExists(atPath: prepared[1].path))
        #expect(FileManager.default.fileExists(atPath: prepared[2].path))
        await service.purgePreparedDocuments(accountID: accountID)
    }

    @Test("Account purge invalidates a document finishing after teardown")
    func accountPurgeInvalidatesLateDocument() async {
        let source = URL(
            string: "https://api.nexus-corp.ru/files/media/late.pdf"
        )!
        let client = MediaRecordingHTTPClient(responses: [HTTPResponse(
            statusCode: 200,
            headers: [:],
            body: Data(#"{"url":"\#(source.absoluteString)"}"#.utf8)
        )])
        let downloader = DelayedMediaDownloader()
        let service = OrdinaryMediaResourceService(
            client: client,
            mediaBaseURL: mediaBaseURL,
            downloader: downloader
        )
        let task = Task {
            try await service.prepareDocument(
                attachment(url: source, kind: .document),
                accountID: accountID
            )
        }
        for _ in 0..<100 where await downloader.requestCount == 0 {
            try? await Task.sleep(for: .milliseconds(2))
        }
        #expect(await downloader.requestCount == 1)
        await service.purgePreparedDocuments(accountID: accountID)
        do {
            _ = try await task.value
            Issue.record("Late document must not survive account purge")
        } catch {
            #expect(error as? NexusError == .cancelled)
        }
    }

    private func attachment(
        url: URL,
        kind: MediaKind = .photo,
        name: String? = nil,
        protected: Bool = false,
        viewOnce: Bool = false
    ) -> MediaAttachment {
        MediaAttachment(
            assetID: AssetID(UUID().uuidString),
            kind: kind,
            remoteURL: url,
            fileName: name,
            isProtected: protected,
            isViewOnce: viewOnce
        )
    }

    private func mediaDocumentResponse(
        id: String,
        revision: Int64,
        playback: URL,
        poster: URL
    ) -> Data {
        let digest = String(repeating: "a", count: 64)
        return Data(
            """
            {
              "id":"\(id)",
              "kind":"gif",
              "status":"ready",
              "revision":\(revision),
              "width":640,
              "height":360,
              "duration_ms":1250,
              "codec":"h264",
              "has_audio":false,
              "attributes":{"label":"canonical-v\(revision)"},
              "primary":{
                "role":"playback",
                "mime_type":"video/mp4",
                "byte_size":4096,
                "sha256":"\(digest)",
                "url":"\(playback.absoluteString)",
                "width":640,
                "height":360,
                "duration_ms":1250
              },
              "variants":[{
                "role":"poster",
                "mime_type":"image/jpeg",
                "byte_size":1024,
                "sha256":"\(digest)",
                "url":"\(poster.absoluteString)",
                "width":640,
                "height":360
              }]
            }
            """.utf8
        )
    }
}

@Suite("Media store cancellation", .serialized)
@MainActor
struct OrdinaryMediaStoreCancellationTests {
    @Test("A cancelled stale resolution cannot replace the newer URL")
    func staleResolutionIsIgnored() async {
        let repository = DelayedMediaRepository()
        let store = MessagingStore(repository: repository, draftDebounce: .zero)
        let attachment = MediaAttachment(
            assetID: AssetID("asset"),
            kind: .photo,
            remoteURL: URL(
                string: "https://api.nexus-corp.ru/files/media/source.jpg"
            )!
        )

        store.prepareMedia(attachment, forceRefresh: true)
        #expect(await eventually { await repository.resolveCalls == 1 })
        store.prepareMedia(attachment, forceRefresh: true)
        #expect(await eventually {
            store.mediaResourcePhase(for: attachment) == .ready(URL(
                string: "https://api.nexus-corp.ru/files/media/new.jpg"
            )!)
        })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(store.mediaResourcePhase(for: attachment) == .ready(URL(
            string: "https://api.nexus-corp.ru/files/media/new.jpg"
        )!))
        store.cancelAllTasks()
    }

    @Test("MP4 GIF poster refresh is thumbnail-scoped and bounded to one retry")
    func posterRefreshIsIndependentAndBounded() async {
        let repository = DelayedMediaRepository()
        let store = MessagingStore(repository: repository, draftDebounce: .zero)
        let attachment = MediaAttachment(
            assetID: AssetID("gif-poster"),
            kind: .gif,
            remoteURL: URL(
                string: "https://api.nexus-corp.ru/files/media/loop.mp4"
            ),
            documentID: "gif-document",
            documentRevision: 7,
            posterURL: URL(
                string: "https://api.nexus-corp.ru/files/media/poster.jpg"
            )
        )

        store.preparePoster(attachment)
        #expect(await eventually {
            store.posterResourcePhase(for: attachment) == .ready(URL(
                string: "https://api.nexus-corp.ru/files/media/old.jpg"
            )!)
        })
        store.posterPlaybackFailed(attachment)
        #expect(await eventually {
            store.posterResourcePhase(for: attachment) == .ready(URL(
                string: "https://api.nexus-corp.ru/files/media/new.jpg"
            )!)
        })
        #expect(await repository.preferThumbnailValues == [true, true])
        #expect(await repository.forceRefreshValues == [false, true])

        store.posterPlaybackFailed(attachment)
        guard case .failed = store.posterResourcePhase(for: attachment) else {
            Issue.record("A second poster decode failure must be terminal")
            store.cancelAllTasks()
            return
        }
        #expect(await repository.resolveCalls == 2)
        store.cancelAllTasks()
    }

    @Test("Store rejects remote share URLs and never starts protected export")
    func sharePreparationFailsClosed() async {
        let repository = DelayedMediaRepository()
        let store = MessagingStore(repository: repository, draftDebounce: .zero)
        let ordinary = MediaAttachment(
            assetID: AssetID("share-ordinary"),
            kind: .photo,
            remoteURL: URL(
                string: "https://api.nexus-corp.ru/files/media/photo.jpg"
            )!
        )
        let protected = MediaAttachment(
            assetID: AssetID("share-protected"),
            kind: .photo,
            remoteURL: ordinary.remoteURL,
            isProtected: true
        )

        store.prepareMediaForSharing(protected)
        #expect(store.shareResourcePhase(for: protected) == .idle)
        #expect(await repository.shareCalls == 0)

        store.prepareMediaForSharing(ordinary)
        #expect(await eventually {
            if case .failed = store.shareResourcePhase(for: ordinary) {
                return true
            }
            return false
        })
        #expect(await repository.shareCalls == 1)
        store.cancelAllTasks()
    }

    @Test("Changed media revision clears ready state and rejects a late old task")
    func revisionChangeInvalidatesPreparedResources() async throws {
        let assetID = AssetID("revision-aware-asset")
        let first = revisionMessage(assetID: assetID, revision: 1)
        let second = revisionMessage(assetID: assetID, revision: 2)
        let third = revisionMessage(assetID: assetID, revision: 3)
        let repository = RevisionChangingMediaRepository(
            initial: first,
            updates: [second, third]
        )
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )
        store.start()
        #expect(await eventually {
            let waiterCount = await repository.waiterCount
            return store.messages.first?.clientMessageID
                == first.clientMessageID && waiterCount == 1
        })

        let firstAttachment = try #require(first.singleAttachment)
        store.prepareMedia(firstAttachment, forceRefresh: true)
        let firstResolved = URL(
            string: "https://api.nexus-corp.ru/files/media/resolved-rev1.jpg"
        )!
        #expect(await eventually {
            store.mediaResourcePhase(for: firstAttachment)
                == .ready(firstResolved)
        })
        store.preparePoster(firstAttachment)
        #expect(await eventually {
            store.posterResourcePhase(for: firstAttachment)
                == .ready(firstResolved)
        })

        await repository.releaseNextRefresh()
        let secondAttachment = try #require(second.singleAttachment)
        #expect(await eventually {
            store.messages.first?.singleAttachment?.documentRevision == 2
                && store.mediaResourcePhase(for: secondAttachment) == .idle
                && store.posterResourcePhase(for: secondAttachment) == .idle
                && !store.isRefreshing
        })

        store.refresh()
        #expect(await eventually { await repository.waiterCount == 1 })
        store.prepareMedia(secondAttachment, forceRefresh: true)
        #expect(await eventually {
            let callCount = await repository.resolveCallCount
            return store.mediaResourcePhase(for: secondAttachment) == .loading
                && callCount >= 2
        })

        await repository.releaseNextRefresh()
        let thirdAttachment = try #require(third.singleAttachment)
        #expect(await eventually {
            store.messages.first?.singleAttachment?.documentRevision == 3
                && store.mediaResourcePhase(for: thirdAttachment) == .idle
                && store.posterResourcePhase(for: thirdAttachment) == .idle
        })
        try? await Task.sleep(for: .milliseconds(120))
        #expect(store.mediaResourcePhase(for: thirdAttachment) == .idle)

        store.prepareMedia(thirdAttachment, forceRefresh: true)
        let thirdResolved = URL(
            string: "https://api.nexus-corp.ru/files/media/resolved-rev3.jpg"
        )!
        #expect(await eventually {
            store.mediaResourcePhase(for: thirdAttachment)
                == .ready(thirdResolved)
        })
        store.cancelAllTasks()
    }

    @Test("Refreshed document commits before publish and an older race loses")
    func refreshedDocumentIsDurableAndMonotonic() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "media-store-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let assetID = AssetID("durable-media-asset")
        let firstDocument = mediaDocument(revision: 1)
        let secondDocument = mediaDocument(revision: 2)
        let thirdDocument = mediaDocument(revision: 3)
        let rotatedThirdDocument = mediaDocument(
            revision: 3,
            urlSuffix: "3-rotated"
        )
        let first = revisionMessage(
            assetID: assetID,
            revision: 1,
            document: firstDocument
        )
        let database = try NexusDatabase(path: path)
        try await database.upsert([first])
        let oldPoster = URL(
            string: "https://api.nexus-corp.ru/files/media/poster-ready-v1.jpg"
        )!
        let remote = RacingMediaDocumentRemote(
            timeline: first,
            responses: [
                .init(
                    delay: .zero,
                    resolution: OrdinaryMediaResourceResolution(url: oldPoster)
                ),
                .init(
                    delay: .milliseconds(100),
                    resolution: OrdinaryMediaResourceResolution(
                        url: try #require(secondDocument.primary?.url),
                        refreshedDocument: secondDocument
                    )
                ),
                .init(
                    delay: .zero,
                    resolution: OrdinaryMediaResourceResolution(
                        url: try #require(thirdDocument.primary?.url),
                        refreshedDocument: thirdDocument
                    )
                ),
                .init(
                    delay: .zero,
                    resolution: OrdinaryMediaResourceResolution(
                        url: try #require(rotatedThirdDocument.primary?.url),
                        refreshedDocument: rotatedThirdDocument
                    )
                ),
            ]
        )
        let repository = MessagingRepository(
            context: MessagingContext(
                accountID: first.accountID,
                chatID: first.chatID,
                currentUserID: UserID(
                    "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
                )
            ),
            remote: remote,
            cache: database,
            drafts: database
        )
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )
        store.start()
        #expect(await eventually {
            store.messages.first?.singleAttachment?.documentRevision == 1
                && !store.isRefreshing
        })
        let firstAttachment = try #require(
            store.messages.first?.singleAttachment
        )

        store.preparePoster(firstAttachment)
        #expect(await eventually {
            store.posterResourcePhase(for: firstAttachment)
                == .ready(oldPoster)
        })

        store.prepareMedia(firstAttachment, forceRefresh: true)
        #expect(await eventually { await remote.resolveCallCount == 2 })
        store.prepareMedia(firstAttachment, forceRefresh: true)
        let winningURL = try #require(thirdDocument.primary?.url)
        #expect(await eventually {
            store.messages.first?.singleAttachment?.documentRevision == 3
                && store.messages.first?.singleAttachment?.document
                    == thirdDocument
                && store.mediaResourcePhase(for: firstAttachment)
                    == .ready(winningURL)
                && store.posterResourcePhase(for: firstAttachment) == .idle
        })

        // The first transport deliberately ignores cancellation and returns
        // revision 2 late. Neither memory nor the durable row may roll back.
        try? await Task.sleep(for: .milliseconds(160))
        #expect(store.messages.first?.singleAttachment?.documentRevision == 3)
        #expect(
            store.mediaResourcePhase(for: firstAttachment)
                == .ready(winningURL)
        )
        let persisted = try #require(try await database.messages(
            accountID: first.accountID,
            chatID: first.chatID,
            beforeSequence: nil,
            limit: 20
        ).first)
        #expect(persisted.singleAttachment?.documentRevision == 3)
        #expect(persisted.singleAttachment?.document == thirdDocument)
        #expect(await remote.resolveCallCount == 3)

        let thirdAttachment = try #require(
            store.messages.first?.singleAttachment
        )
        store.prepareMedia(thirdAttachment, forceRefresh: true)
        let rotatedURL = try #require(rotatedThirdDocument.primary?.url)
        #expect(await eventually {
            store.messages.first?.singleAttachment?.document
                == rotatedThirdDocument
                && store.mediaResourcePhase(for: thirdAttachment)
                    == .ready(rotatedURL)
        })
        let rotatedPersisted = try #require(try await database.messages(
            accountID: first.accountID,
            chatID: first.chatID,
            beforeSequence: nil,
            limit: 20
        ).first)
        #expect(
            rotatedPersisted.singleAttachment?.document
                == rotatedThirdDocument
        )
        #expect(await remote.resolveCallCount == 4)
        store.cancelAllTasks()
    }

    @Test("Concurrent playback and poster keep both ready phases")
    func concurrentPlaybackAndPosterBothFinish() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "media-siblings-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let assetID = AssetID("sibling-media-asset")
        let firstDocument = mediaDocument(revision: 1)
        let refreshedDocument = mediaDocument(revision: 2)
        let first = revisionMessage(
            assetID: assetID,
            revision: 1,
            document: firstDocument
        )
        let playbackURL = try #require(refreshedDocument.primary?.url)
        let posterURL = try #require(
            refreshedDocument.variant(role: "poster")?.url
        )
        let database = try NexusDatabase(path: path)
        try await database.upsert([first])
        let remote = RacingMediaDocumentRemote(
            timeline: first,
            responses: [
                .init(
                    delay: .milliseconds(80),
                    resolution: OrdinaryMediaResourceResolution(
                        url: playbackURL,
                        refreshedDocument: refreshedDocument
                    )
                ),
                .init(
                    delay: .zero,
                    resolution: OrdinaryMediaResourceResolution(
                        url: posterURL,
                        refreshedDocument: refreshedDocument
                    )
                ),
            ]
        )
        let repository = MessagingRepository(
            context: MessagingContext(
                accountID: first.accountID,
                chatID: first.chatID,
                currentUserID: UserID(
                    "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
                )
            ),
            remote: remote,
            cache: database,
            drafts: database
        )
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )
        store.start()
        #expect(await eventually {
            store.messages.first?.singleAttachment?.document
                == firstDocument && !store.isRefreshing
        })
        let attachment = try #require(
            store.messages.first?.singleAttachment
        )

        store.prepareMedia(attachment, forceRefresh: true)
        #expect(await eventually { await remote.resolveCallCount == 1 })
        store.preparePoster(attachment, forceRefresh: true)

        #expect(await eventually {
            store.messages.first?.singleAttachment?.document
                == refreshedDocument
                && store.mediaResourcePhase(for: attachment)
                    == .ready(playbackURL)
                && store.posterResourcePhase(for: attachment)
                    == .ready(posterURL)
        })
        let persisted = try #require(try await database.messages(
            accountID: first.accountID,
            chatID: first.chatID,
            beforeSequence: nil,
            limit: 20
        ).first)
        #expect(persisted.singleAttachment?.document == refreshedDocument)
        #expect(await remote.resolveCallCount == 2)
        store.cancelAllTasks()
    }

    @Test("Same-revision URL race has one durable and observable winner")
    func sameRevisionRotationRaceUsesExpectedProjectionCAS() async throws {
        let path = FileManager.default.temporaryDirectory
            .appending(path: "media-cas-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let assetID = AssetID("same-revision-race-asset")
        let firstDocument = mediaDocument(revision: 1)
        let losingDocument = mediaDocument(
            revision: 2,
            urlSuffix: "2-losing"
        )
        let winningDocument = mediaDocument(
            revision: 2,
            urlSuffix: "2-winning"
        )
        let first = revisionMessage(
            assetID: assetID,
            revision: 1,
            document: firstDocument
        )
        let losingURL = try #require(losingDocument.primary?.url)
        let winningPosterURL = try #require(
            winningDocument.variant(role: "poster")?.url
        )
        let database = try NexusDatabase(path: path)
        try await database.upsert([first])
        let remote = RacingMediaDocumentRemote(
            timeline: first,
            responses: [
                .init(
                    delay: .milliseconds(100),
                    resolution: OrdinaryMediaResourceResolution(
                        url: losingURL,
                        refreshedDocument: losingDocument
                    )
                ),
                .init(
                    delay: .zero,
                    resolution: OrdinaryMediaResourceResolution(
                        url: winningPosterURL,
                        refreshedDocument: winningDocument
                    )
                ),
            ]
        )
        let repository = MessagingRepository(
            context: MessagingContext(
                accountID: first.accountID,
                chatID: first.chatID,
                currentUserID: UserID(
                    "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
                )
            ),
            remote: remote,
            cache: database,
            drafts: database
        )
        let store = MessagingStore(
            repository: repository,
            draftDebounce: .zero
        )
        store.start()
        #expect(await eventually {
            store.messages.first?.singleAttachment?.document
                == firstDocument && !store.isRefreshing
        })
        let attachment = try #require(
            store.messages.first?.singleAttachment
        )

        store.prepareMedia(attachment, forceRefresh: true)
        #expect(await eventually { await remote.resolveCallCount == 1 })
        store.preparePoster(attachment, forceRefresh: true)
        #expect(await eventually {
            store.messages.first?.singleAttachment?.document
                == winningDocument
                && store.posterResourcePhase(for: attachment)
                    == .ready(winningPosterURL)
        })

        // The losing request still has to finish its durable CAS and return to
        // MainActor after the fake transport delay. Wait for that observable
        // completion instead of assuming a fixed scheduler/SQLite latency.
        #expect(await eventually {
            store.mediaResourcePhase(for: attachment) == .idle
        })
        #expect(
            store.messages.first?.singleAttachment?.document
                == winningDocument
        )
        #expect(store.mediaResourcePhase(for: attachment) == .idle)
        #expect(
            store.posterResourcePhase(for: attachment)
                == .ready(winningPosterURL)
        )
        let persisted = try #require(try await database.messages(
            accountID: first.accountID,
            chatID: first.chatID,
            beforeSequence: nil,
            limit: 20
        ).first)
        #expect(persisted.singleAttachment?.document == winningDocument)
        #expect(await remote.resolveCallCount == 2)
        store.cancelAllTasks()
    }

    private func revisionMessage(
        assetID: AssetID,
        revision: Int64,
        document: MediaDocument? = nil
    ) -> Message {
        let attachment = MediaAttachment(
            assetID: assetID,
            kind: .gif,
            remoteURL: URL(
                string: "https://api.nexus-corp.ru/files/media/rev\(revision).jpg"
            ),
            documentID: "document-revision-aware",
            documentRevision: revision,
            document: document,
            playbackURL: document?.primary?.url,
            posterURL: URL(
                string: "https://api.nexus-corp.ru/files/media/poster-rev\(revision).jpg"
            )
        )
        return Message(
            accountID: AccountID("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"),
            chatID: ChatID("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"),
            messageID: MessageID("media-message"),
            clientMessageID: ClientMessageID("media-client"),
            senderID: UserID("cccccccc-cccc-4ccc-8ccc-cccccccccccc"),
            content: .media(caption: nil, attachments: [attachment]),
            createdAt: Date(timeIntervalSince1970: 1_000),
            sequence: 1,
            version: revision,
            deliveryState: .accepted,
            isOutgoing: false
        )
    }

    private func mediaDocument(
        revision: Int64,
        urlSuffix: String? = nil
    ) -> MediaDocument {
        let digest = String(repeating: "c", count: 64)
        let suffix = urlSuffix ?? String(revision)
        return MediaDocument(
            id: "document-revision-aware",
            kind: "gif",
            status: "ready",
            revision: revision,
            width: 640,
            height: 360,
            durationMilliseconds: 1_250,
            codec: "h264",
            attributes: ["revision": .integer(revision)],
            primary: MediaDocumentFile(
                role: "playback",
                mimeType: "video/mp4",
                byteSize: 4_096,
                sha256: digest,
                url: URL(
                    string:
                        "https://cdn.nexus-corp.ru/files/media/revision-\(suffix).mp4"
                )!,
                width: 640,
                height: 360,
                durationMilliseconds: 1_250
            ),
            variants: [
                MediaDocumentFile(
                    role: "poster",
                    mimeType: "image/jpeg",
                    byteSize: 1_024,
                    sha256: digest,
                    url: URL(
                        string:
                            "https://cdn.nexus-corp.ru/files/media/revision-\(suffix).jpg"
                    )!,
                    width: 640,
                    height: 360
                ),
            ]
        )
    }

    private func eventually(
        attempts: Int = 200,
        _ value: @escaping @MainActor () async -> Bool
    ) async -> Bool {
        for _ in 0..<attempts {
            if await value() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await value()
    }
}

private actor MediaRecordingHTTPClient: NexusHTTPClient {
    private var responses: [HTTPResponse]
    private(set) var requests: [APIRequest] = []
    private let responseDelay: Duration

    init(
        responses: [HTTPResponse],
        responseDelay: Duration = .zero
    ) {
        self.responses = responses
        self.responseDelay = responseDelay
    }

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw NexusError.transport }
        let response = responses.removeFirst()
        if responseDelay > .zero {
            try await Task.sleep(for: responseDelay)
        }
        return response
    }
}

private actor MediaRecordingDownloader: MediaDocumentDownloadTransport {
    private let payload: Data
    private(set) var requestedURLs: [URL] = []
    private(set) var maximumByteCounts: [Int64] = []

    init(payload: Data = Data("document".utf8)) { self.payload = payload }

    func download(
        from url: URL,
        maximumBytes: Int64
    ) async throws -> MediaDocumentDownload {
        requestedURLs.append(url)
        maximumByteCounts.append(maximumBytes)
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try payload.write(to: temporary, options: .atomic)
        return MediaDocumentDownload(
            temporaryURL: temporary,
            finalURL: url,
            statusCode: 200,
            expectedByteCount: Int64(payload.count)
        )
    }
}

private actor DelayedMediaDownloader: MediaDocumentDownloadTransport {
    private(set) var requestCount = 0

    func download(
        from url: URL,
        maximumBytes: Int64
    ) async throws -> MediaDocumentDownload {
        _ = maximumBytes
        requestCount += 1
        try? await Task.sleep(for: .milliseconds(50))
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try Data("late".utf8).write(to: temporary, options: .atomic)
        return MediaDocumentDownload(
            temporaryURL: temporary,
            finalURL: url,
            statusCode: 200,
            expectedByteCount: 4
        )
    }
}

private actor DelayedMediaRepository: MessagingRepositoryProtocol {
    private(set) var resolveCalls = 0
    private(set) var shareCalls = 0
    private(set) var preferThumbnailValues: [Bool] = []
    private(set) var forceRefreshValues: [Bool] = []

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        return MessagingBootstrap(messages: [])
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        return MessagingSnapshot(messages: [], nextCursor: nil)
    }

    func enqueueText(_ text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("unused")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        .rejected(message, reason: .invariantViolation("unused"))
    }

    func resolveOrdinaryMediaURL(
        _ attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> URL {
        _ = attachment
        resolveCalls += 1
        preferThumbnailValues.append(preferThumbnail)
        forceRefreshValues.append(forceRefresh)
        if resolveCalls == 1 {
            // Deliberately ignore cancellation to prove the store's generation
            // gate, not only cooperative sleep, rejects this stale value.
            try? await Task.sleep(for: .milliseconds(70))
            return URL(
                string: "https://api.nexus-corp.ru/files/media/old.jpg"
            )!
        }
        return URL(
            string: "https://api.nexus-corp.ru/files/media/new.jpg"
        )!
    }

    func prepareOrdinaryMediaForSharing(
        _ attachment: MediaAttachment
    ) async throws -> URL {
        _ = attachment
        shareCalls += 1
        return URL(
            string: "https://api.nexus-corp.ru/files/media/signed.jpg?token=secret"
        )!
    }

    func saveDraft(_ value: String) async throws { _ = value }
}

private actor RevisionChangingMediaRepository: MessagingRepositoryProtocol {
    private let initial: Message
    private var updates: [Message]
    private var refreshWaiters:
        [CheckedContinuation<MessagingSnapshot, Never>] = []
    private(set) var resolveCallCount = 0

    init(initial: Message, updates: [Message]) {
        self.initial = initial
        self.updates = updates
    }

    var waiterCount: Int { refreshWaiters.count }

    func bootstrap(limit: Int) async throws -> MessagingBootstrap {
        _ = limit
        return MessagingBootstrap(messages: [initial])
    }

    func refresh(before: PageCursor?, limit: Int) async throws
        -> MessagingSnapshot
    {
        _ = before
        _ = limit
        return await withCheckedContinuation { continuation in
            refreshWaiters.append(continuation)
        }
    }

    func releaseNextRefresh() {
        guard !refreshWaiters.isEmpty, !updates.isEmpty else { return }
        let continuation = refreshWaiters.removeFirst()
        let message = updates.removeFirst()
        continuation.resume(returning: MessagingSnapshot(
            messages: [message],
            nextCursor: nil
        ))
    }

    func enqueueText(_ text: String) async throws -> Message {
        _ = text
        throw NexusError.invariantViolation("unused")
    }

    func submit(_ message: Message) async -> MessageSubmissionResult {
        .rejected(message, reason: .invariantViolation("unused"))
    }

    func resolveOrdinaryMediaURL(
        _ attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> URL {
        _ = preferThumbnail
        _ = forceRefresh
        resolveCallCount += 1
        let revision = attachment.documentRevision ?? 0
        if revision == 2 {
            // Ignore cancellation so the store's revision/request generation
            // gate, rather than cooperative transport behavior, is proven.
            try? await Task.sleep(for: .milliseconds(80))
        }
        return URL(
            string:
                "https://api.nexus-corp.ru/files/media/resolved-rev\(revision).jpg"
        )!
    }

    func saveDraft(_ value: String) async throws { _ = value }
}

private struct RacingMediaDocumentResponse: Sendable {
    let delay: Duration
    let resolution: OrdinaryMediaResourceResolution
}

private actor RacingMediaDocumentRemote: MessagingRemoteAPIProtocol {
    private let timeline: Message
    private var responses: [RacingMediaDocumentResponse]
    private(set) var resolveCallCount = 0

    init(
        timeline: Message,
        responses: [RacingMediaDocumentResponse]
    ) {
        self.timeline = timeline
        self.responses = responses
    }

    func fetchMessages(
        context: MessagingContext,
        before: PageCursor?,
        limit: Int
    ) async throws -> Page<Message> {
        _ = before
        _ = limit
        guard context.accountID == timeline.accountID,
              context.chatID == timeline.chatID
        else { throw NexusError.forbidden }
        return Page(items: [timeline], next: nil)
    }

    func sendText(
        context: MessagingContext,
        text: String,
        clientMessageID: ClientMessageID
    ) async throws -> Message {
        _ = context
        _ = text
        _ = clientMessageID
        throw NexusError.invariantViolation("unused")
    }

    func resolveOrdinaryMediaResource(
        context: MessagingContext,
        attachment: MediaAttachment,
        preferThumbnail: Bool,
        forceRefresh: Bool
    ) async throws -> OrdinaryMediaResourceResolution {
        _ = preferThumbnail
        _ = forceRefresh
        guard context.accountID == timeline.accountID,
              context.chatID == timeline.chatID,
              attachment.assetID
                == timeline.singleAttachment?.assetID,
              !responses.isEmpty
        else { throw NexusError.forbidden }
        resolveCallCount += 1
        let response = responses.removeFirst()
        if response.delay > .zero {
            // Deliberately ignore cancellation: the durable revision compare,
            // not cooperative transport behavior, must reject the late row.
            try? await Task.sleep(for: response.delay)
        }
        return response.resolution
    }
}

private extension Message {
    var singleAttachment: MediaAttachment? {
        guard case let .media(_, attachments) = content,
              attachments.count == 1
        else { return nil }
        return attachments[0]
    }
}
