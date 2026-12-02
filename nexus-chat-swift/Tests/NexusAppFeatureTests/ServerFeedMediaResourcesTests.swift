import Foundation
import NexusDomain
import NexusFeed
import NexusNetworking
import Testing
@testable import NexusServerFeed

@Suite struct ServerFeedMediaResourcesTests {
    private static let account = AccountID("b7feae4d-5974-4254-813c-1d28639d8dfe")
    private static let document = "efff9377-4a05-4e16-bd39-7b11cf235445"
    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l9sAAAAASUVORK5CYII=")!

    private actor Client: NexusHTTPClient {
        typealias Handler = @Sendable (APIRequest, Int) async throws -> HTTPResponse
        let handler: Handler
        private(set) var requests: [APIRequest] = []
        init(_ handler: @escaping Handler) { self.handler = handler }
        func send(_ request: APIRequest) async throws -> HTTPResponse {
            requests.append(request)
            return try await handler(request, requests.count)
        }
    }

    private static func media(_ id: String = document, path: String? = nil, length: Int = png.count,
                              kind: FeedMediaKind = .photo, mime: String = "image/png", revision: String? = "2") -> FeedMedia {
        var media = FeedMedia(id: id, relativePath: path ?? "/feed/media/\(id)/content", width: 1, height: 1,
                              byteCount: length, kind: kind, mimeType: mime)
        media.serverRevision = revision
        return media
    }

    private static func response(_ data: Data = png, headers: [String: String] = [:], status: Int = 200) -> HTTPResponse {
        HTTPResponse(statusCode: status,
                     headers: ["content-type": "image/png", "content-length": "\(data.count)", "cache-control": "private, no-store"]
                        .merging(headers) { _, rhs in rhs }, body: data)
    }

    @Test func eachLeaseRequiresAVisibleAuthenticatedResponseAndDeniedReadUnlinksOldFiles() async throws {
        let client = Client { _, n in n <= 2 ? Self.response() : Self.response(status: 403) }
        let resources = ServerFeedMediaResources(client: client, accountID: Self.account)
        let item = Self.media(Self.document.uppercased(), path: "/api/feed/media/\(Self.document)/content")
        let first = try await resources.resolve(item)
        let second = try await resources.resolve(item)
        #expect(first != second && first.pathExtension == "png")
        #expect(try Data(contentsOf: first) == Self.png)
        #expect(try Data(contentsOf: second) == Self.png)
        #expect(try first.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #if os(iOS)
        let attributes = try FileManager.default.attributesOfItem(atPath: first.path)
        #expect(attributes[.protectionKey] as? FileProtectionType == .complete)
        #endif
        await #expect(throws: FeedError.permissionDenied) { try await resources.resolve(item) }
        #expect(!FileManager.default.fileExists(atPath: first.path) && !FileManager.default.fileExists(atPath: second.path))
        let requests = await client.requests
        #expect(requests.count == 3)
        for request in requests {
            #expect(request.method == .get && request.path == "/feed/media/\(Self.document)/content" && request.query.isEmpty)
            #expect(request.expectedAccountID == Self.account && request.requiresAuthentication && request.requiresCurrentCredentialOnResponse)
            #expect(request.headers["Range"] == nil && request.headers["Accept"] == "image/png")
            #expect(request.headers["Cache-Control"]?.contains("no-store") == true && request.headers["Authorization"] == nil)
        }
        await resources.revoke()
        await #expect(throws: FeedError.permissionDenied) { try await resources.resolve(item) }
        #expect(await client.requests.count == 3)
    }

    @Test func rejectsUnownedRoutesMetadataAndOverflowBeforeHTTP() async {
        let client = Client { _, _ in Self.response() }
        let resources = ServerFeedMediaResources(client: client, accountID: Self.account)
        let route = "/feed/media/\(Self.document)/content"
        let cases = [Self.media(path: "https://api.nexus-corp.ru" + route), Self.media(path: route + "?secret=x"),
                     Self.media(path: route + "#x"), Self.media(path: "/api/.." + route), Self.media(path: route + "/"),
                     Self.media(path: route.replacingOccurrences(of: "content", with: "%63ontent")),
                     Self.media(path: "/feed/media/\(Self.account.rawValue)/content"), Self.media(length: 0),
                     Self.media(length: 128 * 1_024 * 1_024 + 1), Self.media(kind: .video), Self.media(mime: "image/png\r\nX: yes"),
                     Self.media(revision: "01"), Self.media(revision: nil), Self.media("invalid")]
        for item in cases { await #expect(throws: FeedError.unavailable) { try await resources.resolve(item) } }
        #expect(await client.requests.isEmpty)
        await resources.revoke()
    }

    @Test func validatesResponseLengthMIMEEncodingAndUnexpectedPartial() async {
        let samples = [Self.response(Data([1])), Self.response(headers: ["content-type": "text/html"]),
                       Self.response(headers: ["Content-Type": "image/png"]), Self.response(headers: ["content-length": "+\(Self.png.count)"]),
                       Self.response(headers: ["content-encoding": "gzip"]), Self.response(headers: ["content-range": "bytes 0-5/6"]),
                       Self.response(status: 206), Self.response(status: 302)]
        for response in samples {
            let resources = ServerFeedMediaResources(client: Client { _, _ in response }, accountID: Self.account)
            await #expect(throws: FeedError.unavailable) { try await resources.resolve(Self.media()) }
            await resources.revoke()
        }
    }

    private static let largeCount = LiveAPIClient.defaultMaximumResponseBytes + 1
    private static func chunk(for request: APIRequest, etag: String? = "\"version-A\"", range: String? = nil, status: Int = 206) -> HTTPResponse {
        let interval = request.headers["Range"]!.dropFirst("bytes=".count).split(separator: "-").map { Int($0)! }
        let bytes = Data(repeating: interval[0] == 0 ? 1 : 2, count: interval[1] - interval[0] + 1)
        var headers = ["content-range": range ?? "bytes \(interval[0])-\(interval[1])/\(largeCount)"]
        headers["etag"] = etag
        return response(bytes, headers: headers, status: status)
    }

    @Test func rangesAreContiguousAndConditionalOnTheSameStrongRepresentation() async throws {
        let client = Client { request, _ in Self.chunk(for: request) }
        let resources = ServerFeedMediaResources(client: client, accountID: Self.account)
        let file = try await resources.resolve(Self.media(length: Self.largeCount))
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
        #expect(size == Self.largeCount)
        let handle = try FileHandle(forReadingFrom: file)
        #expect(try handle.read(upToCount: 1) == Data([1]))
        try handle.seek(toOffset: UInt64(Self.largeCount - 1))
        #expect(try handle.read(upToCount: 1) == Data([2]))
        try handle.close()
        let requests = await client.requests
        #expect(requests.count > 1 && requests[0].headers["If-Match"] == nil)
        var offset = 0
        for (index, request) in requests.enumerated() {
            let end = min(offset + 1_024 * 1_024, Self.largeCount) - 1
            #expect(request.headers["Range"] == "bytes=\(offset)-\(end)")
            #expect(index == 0 || request.headers["If-Match"] == "\"version-A\"")
            #expect(request.requiresCurrentCredentialOnResponse && request.expectedAccountID == Self.account)
            offset = end + 1
        }
        #expect(offset == Self.largeCount)
        await resources.revoke()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func rejectsChangedOrUnverifiableRangesAndErasesPartialFiles() async throws {
        for failure in ["no-tag", "weak-tag", "changed-tag", "wrong-range", "ignored-range", "forbidden"] {
            let client = Client { request, n in
                if n == 1 { return Self.response() }
                if n == 2 { return Self.chunk(for: request) }
                switch failure {
                case "no-tag": return Self.chunk(for: request, etag: nil)
                case "weak-tag": return Self.chunk(for: request, etag: "W/\"version-A\"")
                case "changed-tag": return Self.chunk(for: request, etag: "\"version-B\"")
                case "wrong-range": return Self.chunk(for: request, range: "bytes 0-0/2")
                case "ignored-range": return Self.chunk(for: request, status: 200)
                default: return Self.response(status: 403)
                }
            }
            let resources = ServerFeedMediaResources(client: client, accountID: Self.account)
            let sentinel = try await resources.resolve(Self.media(Self.account.rawValue))
            await #expect(throws: (any Error).self) { try await resources.resolve(Self.media(length: Self.largeCount)) }
            let files = try FileManager.default.contentsOfDirectory(atPath: sentinel.deletingLastPathComponent().path)
            #expect(files == [sentinel.lastPathComponent])
            #expect(await client.requests.count == 3)
            await resources.revoke()
        }
    }

    private actor Gate {
        var entered = false
        var observing: CheckedContinuation<Void, Never>?
        var held: CheckedContinuation<Void, Never>?
        func waitForRequest() async {
            if !entered { await withCheckedContinuation { observing = $0 } }
        }
        func hold() async {
            entered = true
            observing?.resume()
            observing = nil
            await withCheckedContinuation { held = $0 }
        }
        func release() { held?.resume(); held = nil }
    }

    @Test func cancellationAndAccountRevocationDiscardEvenANoncooperativeLateResponse() async throws {
        for revoke in [true, false] {
            let gate = Gate()
            let client = Client { _, n in
                if n == 2 { await gate.hold() }
                return Self.response()
            }
            let resources = ServerFeedMediaResources(client: client, accountID: Self.account)
            let original = try await resources.resolve(Self.media())
            let task = Task { try await resources.resolve(Self.media()) }
            await gate.waitForRequest()
            if revoke { await resources.revoke() } else { task.cancel() }
            await gate.release()
            await #expect(throws: (any Error).self) { try await task.value }
            #expect(FileManager.default.fileExists(atPath: original.path) == !revoke)
            if !revoke {
                #expect(try FileManager.default.contentsOfDirectory(atPath: original.deletingLastPathComponent().path) == [original.lastPathComponent])
            }
            await resources.revoke()
        }
    }

    @Test func visibleTilesWaitForABoundedTransportSlotAndCancelledWaitersDoNotSend() async throws {
        let first = Gate(), second = Gate()
        let client = Client { _, n in
            if n == 1 { await first.hold() }
            if n == 2 { await second.hold() }
            return Self.response()
        }
        let resources = ServerFeedMediaResources(client: client, accountID: Self.account)
        let a = Task { try await resources.resolve(Self.media()) }
        await first.waitForRequest()
        let b = Task { try await resources.resolve(Self.media()) }
        await second.waitForRequest()
        let c = Task { try await resources.resolve(Self.media()) }
        let d = Task { try await resources.resolve(Self.media()) }
        c.cancel()
        await #expect(throws: (any Error).self) { try await c.value }
        #expect(await client.requests.count == 2)
        await first.release()
        _ = try await a.value
        _ = try await d.value
        await second.release()
        _ = try await b.value
        #expect(await client.requests.count == 3)
        await resources.revoke()
    }

    @Test func leaseExpiresWithoutASecondResolutionOrLogout() async throws {
        let resources = ServerFeedMediaResources(client: Client { _, _ in Self.response() }, accountID: Self.account, lifetime: .milliseconds(50))
        let url = try await resources.resolve(Self.media())
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while FileManager.default.fileExists(atPath: url.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        await resources.revoke()
    }

    @Test func limitsOutstandingLeasesAndResolvesStickerPayload() async throws {
        let resources = ServerFeedMediaResources(client: Client { _, _ in Self.response() }, accountID: Self.account)
        let sticker = try #require(FeedMediaKind(rawValue: "sticker"))
        let first = try await resources.resolve(Self.media(kind: sticker))
        var last = first
        for _ in 0..<8 { last = try await resources.resolve(Self.media()) }
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: last.deletingLastPathComponent().path).count == 8)
        await resources.revoke()
        #expect(!FileManager.default.fileExists(atPath: last.path))
    }
}
