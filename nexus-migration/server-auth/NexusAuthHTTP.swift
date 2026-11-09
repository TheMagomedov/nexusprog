import Foundation

public enum NexusAuthHTTPError: Error { case invalidEffect, invalidConfiguration }

public struct NexusAuthHTTPTicket: Codable, Sendable, Equatable {
    public let owner: [UInt8]
    public let generation: UInt64
    public let sequence: UInt64
    public let kind: String
    public init(owner: [UInt8], generation: UInt64, sequence: UInt64, kind: String) {
        self.owner = owner; self.generation = generation; self.sequence = sequence; self.kind = kind
    }
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: AnyKey.self)
        guard Set(fields.allKeys.map(\.stringValue)) == Set(["owner", "generation", "sequence", "kind"]) else {
            throw NexusAuthHTTPError.invalidEffect
        }
        owner = try fields.decode([UInt8].self, forKey: AnyKey(stringValue: "owner")!)
        generation = try fields.decode(UInt64.self, forKey: AnyKey(stringValue: "generation")!)
        sequence = try fields.decode(UInt64.self, forKey: AnyKey(stringValue: "sequence")!)
        kind = try fields.decode(String.self, forKey: AnyKey(stringValue: "kind")!)
    }
}

private struct AnyKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

/// JSONDecoder rejects malformed values but coalesces duplicate object keys.
/// Scan structure first without numeric conversion, then let the typed decoder
/// validate scalar grammar. Reject duplicate/escaped-equivalent keys at any depth.
private struct UniqueJSON {
    let bytes: [UInt8]
    var offset = 0
    mutating func validate() throws {
        try value(depth: 0); whitespace()
        guard offset == bytes.count else { throw NexusAuthHTTPError.invalidEffect }
    }
    mutating func whitespace() { while offset < bytes.count && [9, 10, 13, 32].contains(bytes[offset]) { offset += 1 } }
    mutating func consume(_ byte: UInt8) -> Bool {
        whitespace()
        guard offset < bytes.count && bytes[offset] == byte else { return false }
        offset += 1; return true
    }
    mutating func string() throws -> Data {
        whitespace(); let start = offset
        guard consume(34) else { throw NexusAuthHTTPError.invalidEffect }
        while offset < bytes.count {
            let byte = bytes[offset]; offset += 1
            if byte == 34 { return Data(bytes[start..<offset]) }
            if byte == 92 {
                guard offset < bytes.count else { throw NexusAuthHTTPError.invalidEffect }
                offset += 1
            } else if byte < 32 { throw NexusAuthHTTPError.invalidEffect }
        }
        throw NexusAuthHTTPError.invalidEffect
    }
    mutating func value(depth: Int) throws {
        guard depth <= 32 else { throw NexusAuthHTTPError.invalidEffect }
        whitespace()
        guard offset < bytes.count else { throw NexusAuthHTTPError.invalidEffect }
        switch bytes[offset] {
        case 123:
            offset += 1
            var keys = Set<String>()
            if consume(125) { return }
            repeat {
                let token = try string()
                guard let key = try? JSONDecoder().decode(String.self, from: token), keys.insert(key).inserted,
                      keys.count <= 1024, consume(58) else { throw NexusAuthHTTPError.invalidEffect }
                try value(depth: depth + 1)
                if consume(125) { return }
            } while consume(44)
            throw NexusAuthHTTPError.invalidEffect
        case 91:
            offset += 1
            if consume(93) { return }
            repeat {
                try value(depth: depth + 1)
                if consume(93) { return }
            } while consume(44)
            throw NexusAuthHTTPError.invalidEffect
        case 34: _ = try string()
        default:
            let start = offset
            while offset < bytes.count && ![9, 10, 13, 32, 44, 93, 125].contains(bytes[offset]) { offset += 1 }
            guard offset > start else { throw NexusAuthHTTPError.invalidEffect }
        }
    }
}

private func uniqueJSON(_ bytes: Data) throws {
    var scanner = UniqueJSON(bytes: Array(bytes)); try scanner.validate()
}

/// Only an own Rust request effect is executable. The fixed endpoint is never
/// taken from server/user input; credentials cannot become URL components.
public struct NexusAuthHTTPRequest: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let ownerContext: NexusAuthOwnerContext
    public let ticket: NexusAuthHTTPTicket
    public let method: String
    public let path: String
    private let bearer: String?
    private let body: Data
    public var description: String { "NexusAuthHTTPRequest([REDACTED])" }
    public var debugDescription: String { description }

    private struct Effect: Decodable {
        let ticket: NexusAuthHTTPTicket
        let method: String
        let path: String
        let bearer: String?
        let body: [UInt8]
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: AnyKey.self)
            guard Set(fields.allKeys.map(\.stringValue)) == Set(["kind", "ticket", "method", "path", "bearer", "body"]) else {
                throw NexusAuthHTTPError.invalidEffect
            }
            func key(_ name: String) -> AnyKey { AnyKey(stringValue: name)! }
            guard try fields.decode(String.self, forKey: key("kind")) == "request" else { throw NexusAuthHTTPError.invalidEffect }
            ticket = try fields.decode(NexusAuthHTTPTicket.self, forKey: key("ticket"))
            method = try fields.decode(String.self, forKey: key("method"))
            path = try fields.decode(String.self, forKey: key("path"))
            bearer = try fields.decodeIfPresent(String.self, forKey: key("bearer"))
            body = try fields.decode([UInt8].self, forKey: key("body"))
        }
    }

    public init(effectJSON: Data, ownerContext: NexusAuthOwnerContext) throws {
        guard effectJSON.count <= 1024 * 1024 else { throw NexusAuthHTTPError.invalidEffect }
        try uniqueJSON(effectJSON)
        let effect: Effect
        do { effect = try JSONDecoder().decode(Effect.self, from: effectJSON) }
        catch { throw NexusAuthHTTPError.invalidEffect }
        try self.init(effect, ownerContext: ownerContext)
    }

    public init(replyJSON: Data, ownerContext: NexusAuthOwnerContext) throws {
        struct Envelope: Decodable {
            struct Result: Decodable { let effect: Effect?; let failure: Failure? }
            struct Failure: Decodable { let code: String }
            let version: Int; let ok: Bool; let result: Result?
        }
        guard replyJSON.count <= 2 * 1024 * 1024 else { throw NexusAuthHTTPError.invalidEffect }
        try uniqueJSON(replyJSON)
        let envelope: Envelope
        do { envelope = try JSONDecoder().decode(Envelope.self, from: replyJSON) }
        catch { throw NexusAuthHTTPError.invalidEffect }
        guard envelope.version == 1, envelope.ok, envelope.result?.failure == nil,
              let effect = envelope.result?.effect else { throw NexusAuthHTTPError.invalidEffect }
        try self.init(effect, ownerContext: ownerContext)
    }

    private init(_ effect: Effect, ownerContext: NexusAuthOwnerContext) throws {
        let routes = ["send_code": "/send-code", "verify_code": "/verify-code", "set_profile": "/set-profile",
                      "current_user": "/users/me", "refresh": "/refresh-token"]
        guard ownerContext != .session || effect.ticket.kind == "refresh",
              effect.ticket.owner.count == 32, effect.ticket.sequence > 0,
              routes[effect.ticket.kind] == effect.path, effect.body.count <= 128 * 1024 else { throw NexusAuthHTTPError.invalidEffect }
        if effect.ticket.kind == "current_user" {
            guard effect.method == "GET", effect.body.isEmpty, let bearer = effect.bearer,
                  !bearer.isEmpty, bearer.utf8.count <= 16 * 1024,
                  bearer.utf8.allSatisfy({ (0x21...0x7e).contains($0) }) else { throw NexusAuthHTTPError.invalidEffect }
        } else {
            guard effect.method == "POST", effect.bearer == nil, !effect.body.isEmpty else { throw NexusAuthHTTPError.invalidEffect }
            struct ObjectBody: Decodable {
                init(from decoder: Decoder) throws { _ = try decoder.container(keyedBy: AnyKey.self) }
            }
            let raw = Data(effect.body)
            try uniqueJSON(raw)
            guard (try? JSONDecoder().decode(ObjectBody.self, from: raw)) != nil else { throw NexusAuthHTTPError.invalidEffect }
        }
        self.ownerContext = ownerContext
        ticket = effect.ticket; method = effect.method; path = effect.path
        bearer = effect.bearer; body = Data(effect.body)
    }

    fileprivate var fixedURL: URL { URL(string: "https://api.nexus-corp.ru/api" + path)! }
    fileprivate func urlRequest(timeout: TimeInterval, client: NexusAuthHTTPClient) -> URLRequest {
        var request = URLRequest(url: fixedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ios", forHTTPHeaderField: "X-Nexus-Client-Platform")
        request.setValue(String(client.build), forHTTPHeaderField: "X-Nexus-App-Build")
        request.setValue(client.version, forHTTPHeaderField: "X-Nexus-App-Version")
        request.setValue("nexus-native-backend-delta/1", forHTTPHeaderField: "X-Nexus-Contract-ID")
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        if method == "POST" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    fileprivate func permits(status: Int) -> Bool {
        if status == 200 || status == 429 || (500...599).contains(status) { return true }
        switch ticket.kind {
        case "send_code": return [400, 409, 422].contains(status)
        case "verify_code": return [400, 422].contains(status)
        case "set_profile": return [400, 401, 403, 409, 422].contains(status)
        case "current_user", "refresh": return [401, 403].contains(status)
        default: return false
        }
    }
}

public struct NexusAuthHTTPTime: Sendable {
    public let monotonicMS: UInt64
    public let unixMS: UInt64?
    public init(monotonicMS: UInt64, unixMS: UInt64?) { self.monotonicMS = monotonicMS; self.unixMS = unixMS }
}

/// Supply the actual app build/version when wiring the application. Tests use
/// explicit synthetic values; the executor never fabricates production metadata.
public struct NexusAuthHTTPClient: Sendable {
    public let build: UInt64
    public let version: String
    public init(build: UInt64, version: String) throws {
        guard build > 0, !version.isEmpty, version.utf8.count <= 64,
              version.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [43, 45, 46, 95].contains($0) }) else {
            throw NexusAuthHTTPError.invalidConfiguration
        }
        self.build = build; self.version = version
    }
}

public enum NexusAuthHTTPUnknownReason: String, Sendable {
    case cancelled, timeout, network, redirected, nonHTTP, unexpectedStatus, unexpectedURL, responseTooLarge
}

/// Trusted response-header control, independent of mutation acceptance. A driver
/// must latch this gate before continuing UI/network; it does not revoke tokens.
public enum NexusAuthHTTPControl: String, Sendable {
    case upgradeRequired
}

public struct NexusAuthHTTPResult: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let ownerContext: NexusAuthOwnerContext
    public let ticket: NexusAuthHTTPTicket
    public let status: UInt16?
    public let body: Data
    public let retryAfter: [String]
    public let receivedUnixMS: UInt64?
    public let completedAt: NexusAuthHTTPTime
    public let unknownReason: NexusAuthHTTPUnknownReason?
    public let control: NexusAuthHTTPControl?
    public var description: String { "NexusAuthHTTPResult([REDACTED])" }
    public var debugDescription: String { description }

    /// The caller still verifies active ownership before applying this callback.
    /// Unknown outcomes never masquerade as definite OTP/refresh nonacceptance.
    public func rustAction() throws -> Data {
        struct Action: Encodable {
            let action: String; let ticket: NexusAuthHTTPTicket
            let status: UInt16?; let body: [UInt8]?; let retry_after: [String]?
            let received_unix_ms: UInt64?; let now_ms: UInt64?
        }
        let unknown = unknownReason != nil
        return try JSONEncoder().encode(Action(action: unknown ? "transport_unknown" : (ownerContext == .session ? "receive_refresh" : "receive"),
            ticket: ticket, status: unknown ? nil : status, body: unknown ? nil : Array(body),
            retry_after: unknown ? nil : retryAfter, received_unix_ms: unknown ? nil : receivedUnixMS,
            now_ms: unknown && ownerContext != .durableFlow ? nil : completedAt.monotonicMS))
    }
}

/// No application retry, URL redirect, cookie, cache, credential storage or UI
/// integration. Each invocation gets a fresh ephemeral URLSession. Production
/// initializers cannot install a URLProtocol override or change the origin.
public struct NexusAuthHTTPExecutor: Sendable {
    private let client: NexusAuthHTTPClient
    private let timeout: TimeInterval
    private let protocols: [URLProtocol.Type]?
    public init(client: NexusAuthHTTPClient, timeout: TimeInterval = 30) throws {
        guard timeout.isFinite, (1...120).contains(timeout) else { throw NexusAuthHTTPError.invalidConfiguration }
        self.client = client; self.timeout = timeout; protocols = nil
    }
    #if NEXUS_HTTP_TESTING
    init(client: NexusAuthHTTPClient, timeout: TimeInterval = 30, testingProtocols: [URLProtocol.Type]) throws {
        guard timeout.isFinite, (1...120).contains(timeout), !testingProtocols.isEmpty else { throw NexusAuthHTTPError.invalidConfiguration }
        self.client = client; self.timeout = timeout; protocols = testingProtocols
    }

    /// Delegate-order proof only. The task is never resumed and no request can
    /// leave the process, including if header handling regresses. URLProtocol
    /// tests separately cover Foundation's actual response delivery.
    func testingTrusted426ThenLateCallbacks(_ request: NexusAuthHTTPRequest,
        clock: @escaping @Sendable () -> NexusAuthHTTPTime)
        -> (atHeaders: NexusAuthHTTPResult?, afterLateCallbacks: NexusAuthHTTPResult?) {
        let worker = HTTPWorker(request: request, client: client, clock: clock)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: request.urlRequest(timeout: timeout, client: client))
        let headers = HTTPURLResponse(url: request.fixedURL, statusCode: 426,
            httpVersion: "HTTP/1.1", headerFields: [:])!
        worker.urlSession(session, dataTask: task, didReceive: headers, completionHandler: { _ in })
        let atHeaders = worker.testingCompletedResult
        worker.urlSession(session, dataTask: task, didReceive: Data(repeating: 65, count: 128 * 1024 + 1))
        worker.urlSession(session, task: task, didCompleteWithError: URLError(.networkConnectionLost))
        worker.cancel()
        return (atHeaders, worker.testingCompletedResult)
    }
    #endif
    public func execute(_ request: NexusAuthHTTPRequest,
                        clock: @escaping @Sendable () -> NexusAuthHTTPTime) async -> NexusAuthHTTPResult {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.httpAdditionalHeaders = [:]
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        if let protocols { configuration.protocolClasses = protocols }
        let worker = HTTPWorker(request: request, client: client, clock: clock)
        return await withTaskCancellationHandler {
            if Task.isCancelled { worker.cancel() }
            return await worker.start(configuration: configuration, timeout: timeout)
        } onCancel: { worker.cancel() }
    }
}

/// The lock covers callbacks, cancellation and continuation ownership. Data is
/// checked before appending, so our response buffer never exceeds 128 KiB.
private final class HTTPWorker: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let maximumBody = 128 * 1024
    private let request: NexusAuthHTTPRequest
    private let client: NexusAuthHTTPClient
    private let clock: @Sendable () -> NexusAuthHTTPTime
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<NexusAuthHTTPResult, Never>?
    private var completed: NexusAuthHTTPResult?
    private var responseStatus: UInt16?
    private var responseBody = Data()
    private var retryAfter: [String] = []
    private var receivedUnixMS: UInt64?

    init(request: NexusAuthHTTPRequest, client: NexusAuthHTTPClient, clock: @escaping @Sendable () -> NexusAuthHTTPTime) {
        self.request = request; self.client = client; self.clock = clock
    }
    func start(configuration: URLSessionConfiguration, timeout: TimeInterval) async -> NexusAuthHTTPResult {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let completed { lock.unlock(); continuation.resume(returning: completed); return }
            self.continuation = continuation
            let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
            queue.name = "chat.nexus.auth-http.callbacks"
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
            let task = session.dataTask(with: request.urlRequest(timeout: timeout, client: client))
            self.session = session; self.task = task
            lock.unlock()
            task.resume()
        }
    }
    func cancel() { finish(.cancelled) }
    #if NEXUS_HTTP_TESTING
    fileprivate var testingCompletedResult: NexusAuthHTTPResult? { lock.withLock { completed } }
    #endif

    private func finish(_ unknown: NexusAuthHTTPUnknownReason?, control: NexusAuthHTTPControl? = nil) {
        let time = clock()
        lock.lock()
        guard completed == nil else { lock.unlock(); return }
        let reason = unknown ?? (responseStatus == nil ? .nonHTTP : nil)
        let result = NexusAuthHTTPResult(ownerContext: request.ownerContext, ticket: request.ticket, status: reason == nil ? responseStatus : nil,
            body: reason == nil ? responseBody : Data(), retryAfter: reason == nil ? retryAfter : [],
            receivedUnixMS: reason == nil ? receivedUnixMS : nil, completedAt: time, unknownReason: reason, control: control)
        completed = result
        responseBody.removeAll(keepingCapacity: false)
        let continuation = continuation, session = session
        self.continuation = nil; self.session = nil; self.task = nil
        lock.unlock()
        session?.invalidateAndCancel()
        continuation?.resume(returning: result)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse else { completionHandler(.cancel); finish(.nonHTTP); return }
        guard response.url == request.fixedURL else { completionHandler(.cancel); finish(.unexpectedURL); return }
        if response.statusCode == 426 {
            // The verified HTTP status is sufficient. Do not read or trust a
            // body flag, follow redirects, or lose this gate to a later body
            // overflow/failure. Completion cancels body loading immediately.
            finish(.unexpectedStatus, control: .upgradeRequired)
            completionHandler(.cancel)
            return
        }
        guard request.permits(status: response.statusCode) else { completionHandler(.cancel); finish(.unexpectedStatus); return }
        guard response.expectedContentLength <= Int64(Self.maximumBody) else { completionHandler(.cancel); finish(.responseTooLarge); return }
        let sample = clock()
        var headers: [String] = []
        for (key, value) in response.allHeaderFields where (key as? String)?.lowercased() == "retry-after" {
            if let value = value as? String, value.utf8.count <= 128 { headers.append(value) }
            else { headers.append("") } // Forces Rust's unusable-header hold.
        }
        lock.lock()
        guard completed == nil else { lock.unlock(); completionHandler(.cancel); return }
        responseStatus = UInt16(response.statusCode)
        retryAfter = headers; receivedUnixMS = sample.unixMS
        lock.unlock()
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard completed == nil else { lock.unlock(); return }
        guard responseStatus != nil, data.count <= Self.maximumBody - responseBody.count else {
            lock.unlock(); finish(.responseTooLarge); return
        }
        responseBody.append(data)
        lock.unlock()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error as? URLError {
            finish(error.code == .cancelled ? .cancelled : error.code == .timedOut ? .timeout : .network)
        } else { finish(error == nil ? nil : .network) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
        finish(.redirected)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse,
                    completionHandler: @escaping @Sendable (CachedURLResponse?) -> Void) { completionHandler(nil) }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // Only OS server-trust evaluation is allowed; never query ambient
        // password/client-certificate stores or create an interactive challenge.
        answer(challenge, completionHandler)
    }
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        answer(challenge, completionHandler)
    }
    private func answer(_ challenge: URLAuthenticationChallenge,
                        _ completion: @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        completion(space.authenticationMethod == NSURLAuthenticationMethodServerTrust && space.host == "api.nexus-corp.ru"
                   ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
}
