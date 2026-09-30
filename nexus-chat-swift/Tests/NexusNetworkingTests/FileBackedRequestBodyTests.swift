import Foundation
import NexusCore
import NexusDomain
import NexusSecurity
import Testing

@testable import NexusNetworking

@Suite("File-backed HTTP request bodies", .serialized)
struct FileBackedRequestBodyTests {
    @Test("Transport streams exact file bytes with authoritative length")
    func transportStreamsFileBody() async throws {
        let payload = Data("bounded-file-body".utf8)
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("request-body-\(UUID().uuidString).bin")
        try payload.write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }
        let fileBody = try #require(APIRequestFileBody(
            fileURL: source,
            byteCount: Int64(payload.count)
        ))

        let host = "file-body-\(UUID().uuidString.lowercased()).example.test"
        let capture = FileBodyCapture()
        FileBodyURLProtocol.install(host: host, capture: capture)
        defer { FileBodyURLProtocol.remove(host: host) }

        let client = try makeClient(host: host)
        let response = try await client.send(APIRequest(
            method: .post,
            path: "/upload",
            headers: [
                "Content-Type": "application/octet-stream",
                // The client must replace this untrusted conflicting value.
                "Content-Length": "1",
            ],
            fileBody: fileBody,
            requiresAuthentication: false
        ))

        #expect(response.statusCode == 201)
        let captured = try #require(capture.snapshot())
        #expect(captured.body == payload)
        #expect(captured.contentLength == String(payload.count))
        #expect(captured.authorization == nil)
    }

    @Test("Transport rejects a file changed after request construction")
    func changedFileFailsClosed() async throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("changed-body-\(UUID().uuidString).bin")
        try Data([0x01, 0x02]).write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }
        let fileBody = try #require(APIRequestFileBody(
            fileURL: source,
            byteCount: 2
        ))
        try Data([0x01, 0x02, 0x03]).write(to: source, options: .atomic)

        let host = "changed-body-\(UUID().uuidString.lowercased()).example.test"
        let capture = FileBodyCapture()
        FileBodyURLProtocol.install(host: host, capture: capture)
        defer { FileBodyURLProtocol.remove(host: host) }

        let client = try makeClient(host: host)
        await #expect(throws: NexusError.invalidInput(
            field: "body",
            message: "Не удалось прочитать файл запроса"
        )) {
            _ = try await client.send(APIRequest(
                method: .post,
                path: "/upload",
                fileBody: fileBody,
                requiresAuthentication: false
            ))
        }
        #expect(capture.snapshot() == nil)
    }

    @Test("Account scope preserves a file body and binds its owner")
    func accountScopePreservesFileBody() async throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("scoped-body-\(UUID().uuidString).bin")
        try Data([0xA1, 0xB2]).write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }
        let fileBody = try #require(APIRequestFileBody(
            fileURL: source,
            byteCount: 2
        ))
        let recorder = FileBodyRequestRecorder()
        let accountID = AccountID("file-body-owner")
        let scoped = AccountScopedHTTPClient(
            base: recorder,
            accountID: accountID
        )

        _ = try await scoped.send(APIRequest(
            method: .post,
            path: "/upload",
            headers: ["Content-Type": "application/octet-stream"],
            fileBody: fileBody,
            timeout: .seconds(19)
        ))

        let forwarded = try #require(await recorder.requests.first)
        #expect(forwarded.fileBody == fileBody)
        #expect(forwarded.body == nil)
        #expect(forwarded.expectedAccountID == accountID)
        #expect(forwarded.timeout == .seconds(19))
    }

    @Test("Authenticated replay reopens and resends the same file body")
    func authenticatedReplayReopensFileBody() async throws {
        let payload = Data("replayable-file-body".utf8)
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent("replay-body-\(UUID().uuidString).bin")
        try payload.write(to: source, options: .atomic)
        defer { try? FileManager.default.removeItem(at: source) }
        let fileBody = try #require(APIRequestFileBody(
            fileURL: source,
            byteCount: Int64(payload.count)
        ))
        let accountID = AccountID("replay-owner")
        let vault = InMemoryCredentialVault(
            tokens: [
                accountID: TokenPair(
                    accessToken: "old-access",
                    refreshToken: "old-refresh"
                ),
            ],
            activeAccountID: accountID
        )
        let host = "replay-body-\(UUID().uuidString.lowercased()).example.test"
        let capture = ReplayFileBodyCapture()
        ReplayFileBodyURLProtocol.install(host: host, capture: capture)
        defer { ReplayFileBodyURLProtocol.remove(host: host) }

        let client = try makeClient(
            host: host,
            protocolClass: ReplayFileBodyURLProtocol.self,
            vault: vault
        )
        let response = try await client.send(APIRequest(
            method: .post,
            path: "/upload",
            fileBody: fileBody,
            expectedAccountID: accountID
        ))

        #expect(response.statusCode == 201)
        let snapshot = capture.snapshot()
        #expect(snapshot.resourceBodies == [payload, payload])
        #expect(snapshot.authorizations == [
            "Bearer old-access", "Bearer new-access",
        ])
        #expect(snapshot.refreshCount == 1)
    }

    private func makeClient(
        host: String,
        protocolClass: AnyClass = FileBodyURLProtocol.self,
        vault: any CredentialVault = InMemoryCredentialVault()
    ) throws -> LiveAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [protocolClass]
        let environment = try AppEnvironment(
            restBaseURL: URL(string: "https://\(host)/api")!,
            realtimeURL: URL(string: "wss://\(host)/ws")!,
            callSignalingURL: URL(
                string: "wss://\(host)/api/calls/signal"
            )!,
            isProduction: true
        )
        return LiveAPIClient(
            environment: environment,
            session: URLSession(configuration: configuration),
            vault: vault,
            metadata: ClientMetadata(version: "test", build: "test"),
            mandatoryUpdateRelay: MandatoryUpdateRelay()
        )
    }
}

private struct ReplayFileBodySnapshot: Equatable {
    let resourceBodies: [Data]
    let authorizations: [String?]
    let refreshCount: Int
}

private final class ReplayFileBodyCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var resourceBodies: [Data] = []
    private var authorizations: [String?] = []
    private var refreshCount = 0

    func recordResource(body: Data, authorization: String?) {
        lock.lock()
        resourceBodies.append(body)
        authorizations.append(authorization)
        lock.unlock()
    }

    func recordRefresh() {
        lock.lock()
        refreshCount += 1
        lock.unlock()
    }

    func snapshot() -> ReplayFileBodySnapshot {
        lock.lock()
        defer { lock.unlock() }
        return ReplayFileBodySnapshot(
            resourceBodies: resourceBodies,
            authorizations: authorizations,
            refreshCount: refreshCount
        )
    }
}

private final class ReplayFileBodyURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var captures:
        [String: ReplayFileBodyCapture] = [:]

    static func install(host: String, capture: ReplayFileBodyCapture) {
        lock.lock()
        captures[host] = capture
        lock.unlock()
    }

    static func remove(host: String) {
        lock.lock()
        captures[host] = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return capture(for: host) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let host = url.host,
              let capture = Self.capture(for: host)
        else {
            client?.urlProtocol(
                self,
                didFailWithError: URLError(.unsupportedURL)
            )
            return
        }
        do {
            let statusCode: Int
            let responseBody: Data
            if url.path.hasSuffix("/refresh-token") {
                capture.recordRefresh()
                statusCode = 200
                responseBody = Data(
                    #"{"access_token":"new-access","refresh_token":"new-refresh"}"#.utf8
                )
            } else {
                let authorization = request.value(
                    forHTTPHeaderField: "Authorization"
                )
                capture.recordResource(
                    body: try readRequestBody(request),
                    authorization: authorization
                )
                statusCode = authorization == "Bearer old-access" ? 401 : 201
                responseBody = Data("{}".utf8)
            }
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            ) else { throw URLError(.badServerResponse) }
            client?.urlProtocol(
                self,
                didReceive: response,
                cacheStoragePolicy: .notAllowed
            )
            client?.urlProtocol(self, didLoad: responseBody)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func capture(for host: String) -> ReplayFileBodyCapture? {
        lock.lock()
        defer { lock.unlock() }
        return captures[host]
    }
}

private actor FileBodyRequestRecorder: NexusHTTPClient {
    private(set) var requests: [APIRequest] = []

    func send(_ request: APIRequest) async throws -> HTTPResponse {
        requests.append(request)
        return HTTPResponse(statusCode: 204, headers: [:], body: Data())
    }
}

private struct CapturedFileBody: Equatable {
    let body: Data
    let contentLength: String?
    let authorization: String?
}

private final class FileBodyCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var value: CapturedFileBody?

    func store(_ value: CapturedFileBody) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func snapshot() -> CapturedFileBody? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private final class FileBodyURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var captures: [String: FileBodyCapture]
        = [:]

    static func install(host: String, capture: FileBodyCapture) {
        lock.lock()
        captures[host] = capture
        lock.unlock()
    }

    static func remove(host: String) {
        lock.lock()
        captures[host] = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return capture(for: host) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let host = url.host,
              let capture = Self.capture(for: host)
        else {
            client?.urlProtocol(
                self,
                didFailWithError: URLError(.unsupportedURL)
            )
            return
        }
        do {
            let body = try readRequestBody(request)
            capture.store(CapturedFileBody(
                body: body,
                contentLength: request.value(
                    forHTTPHeaderField: "Content-Length"
                ),
                authorization: request.value(
                    forHTTPHeaderField: "Authorization"
                )
            ))
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: 201,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            ) else { throw URLError(.badServerResponse) }
            client?.urlProtocol(
                self,
                didReceive: response,
                cacheStoragePolicy: .notAllowed
            )
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func capture(for host: String) -> FileBodyCapture? {
        lock.lock()
        defer { lock.unlock() }
        return captures[host]
    }

}

private func readRequestBody(_ request: URLRequest) throws -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 4_096)
    while true {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count < 0 {
            throw stream.streamError ?? URLError(.cannotDecodeRawData)
        }
        if count == 0 { return result }
        result.append(buffer, count: count)
    }
}
