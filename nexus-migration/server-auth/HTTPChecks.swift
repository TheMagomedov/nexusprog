import Foundation

private enum CheckFailure: Error { case failed(String) }
private func check(_ value: @autoclosure () -> Bool, _ name: String) throws {
    if !value() { throw CheckFailure.failed(name) }
}

private enum Plan: Sendable {
    case response(Int, [String: String], [Data])
    case redirect
    case failure(URLError.Code)
    case wait
    case nonHTTP
    case unexpectedURL(Int)
}

private final class Fixture: @unchecked Sendable {
    private let lock = NSLock()
    private var plan: Plan = .wait
    private var requests: [URLRequest] = []
    func reset(_ plan: Plan) {
        lock.withLock { self.plan = plan; requests = [] }
    }
    func start(_ request: URLRequest) -> Plan { lock.withLock { requests.append(request); return plan } }
    var captured: [URLRequest] { lock.withLock { requests } }
}

private final class FakeHTTP: URLProtocol, @unchecked Sendable {
    static let fixture = Fixture()
    // Intercept EVERY request, including any accidental redirect destination.
    // No fixture execution can fall through to a real network loader.
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let plan = Self.fixture.start(request)
        switch plan {
        case let .response(status, headers, chunks):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for chunk in chunks { client?.urlProtocol(self, didLoad: chunk) }
            client?.urlProtocolDidFinishLoading(self)
        case .redirect:
            let target = URL(string: "https://redirect-fixture.invalid/credential-trap")!
            let response = HTTPURLResponse(url: request.url!, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        case let .failure(code): client?.urlProtocol(self, didFailWithError: URLError(code))
        case .wait: break
        case .nonHTTP:
            client?.urlProtocol(self, didReceive: URLResponse(url: request.url!, mimeType: "text/plain", expectedContentLength: 0, textEncodingName: nil), cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case let .unexpectedURL(status):
            let response = HTTPURLResponse(url: URL(string: "https://other-fixture.invalid/api/verify-code")!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)

        }
    }
    override func stopLoading() { }
}

private struct Effect: Encodable {
    let kind = "request"
    var ticket = NexusAuthHTTPTicket(owner: Array(repeating: 17, count: 32), generation: 18_446_744_073_709_551_614,
                                    sequence: 9_007_199_254_740_993, kind: "verify_code")
    var method = "POST"
    var path = "/verify-code"
    var bearer: String? = nil
    var body = Array("{\"email\":\"fixture@example.invalid\",\"code\":\"001234\"}".utf8)
    enum CodingKeys: String, CodingKey { case kind, ticket, method, path, bearer, body }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind); try c.encode(ticket, forKey: .ticket)
        try c.encode(method, forKey: .method); try c.encode(path, forKey: .path)
        try c.encode(bearer, forKey: .bearer); try c.encode(body, forKey: .body)
    }
}

private let time = NexusAuthHTTPTime(monotonicMS: 9_007_199_254_740_999, unixMS: 1_793_892_374_000)
private func request(_ effect: Effect = Effect(), context: NexusAuthOwnerContext = .flow) throws -> NexusAuthHTTPRequest {
    try NexusAuthHTTPRequest(effectJSON: JSONEncoder().encode(effect), ownerContext: context)
}
private func executor(timeout: TimeInterval = 30) throws -> NexusAuthHTTPExecutor {
    try NexusAuthHTTPExecutor(client: NexusAuthHTTPClient(build: 1, version: "0.0.0-fixture"), timeout: timeout, testingProtocols: [FakeHTTP.self])
}
private func execute(_ plan: Plan, request: NexusAuthHTTPRequest) async throws -> NexusAuthHTTPResult {
    FakeHTTP.fixture.reset(plan)
    return await (try executor()).execute(request, clock: { time })
}
private func unknown(_ result: NexusAuthHTTPResult, _ reason: NexusAuthHTTPUnknownReason,
                     _ original: NexusAuthHTTPRequest) throws {
    try check(result.unknownReason == reason && result.status == nil && result.body.isEmpty,
              "unknown result classification: expected " + reason.rawValue + ", got " + (result.unknownReason?.rawValue ?? "none"))
    struct Callback: Decodable { let action: String; let ticket: NexusAuthHTTPTicket; let status: UInt16? }
    let callback = try JSONDecoder().decode(Callback.self, from: result.rustAction())
    try check(callback.action == "transport_unknown" && callback.ticket == original.ticket && callback.status == nil, "unknown callback changed identity or granted retry")
}

@main private struct HTTPChecks {
    static func main() async {
        do {
            try await verify()
            print("PASS: synthetic URLProtocol auth HTTP checks; no live network or credentials")
        } catch {
            if case let CheckFailure.failed(name) = error { print("FAIL: " + name) }
            else { print("FAIL: auth HTTP fixture rejected an expected case") }
            Foundation.exit(1)
        }
    }

    static func verify() async throws {
        let original = try request()
        let success = try await execute(.response(200, [:], [Data("{\"is_new\":false}".utf8)]), request: original)
        try check(success.status == 200 && success.ticket == original.ticket && success.unknownReason == nil, "ordinary HTTP response")
        try check(FakeHTTP.fixture.captured.count == 1, "automatic request retry")
        let sent = FakeHTTP.fixture.captured[0]
        try check(sent.url?.absoluteString == "https://api.nexus-corp.ru/api/verify-code", "fixed URL changed")
        try check(sent.url?.user == nil && sent.url?.password == nil && sent.url?.query == nil && sent.url?.fragment == nil, "credential or query entered URL")
        try check(sent.httpMethod == "POST" && !sent.httpShouldHandleCookies && sent.value(forHTTPHeaderField: "Cookie") == nil,
                  "ambient cookie or method changed")
        try check(sent.cachePolicy == .reloadIgnoringLocalCacheData && sent.value(forHTTPHeaderField: "Authorization") == nil, "cache or ambient authorization enabled")
        try check(sent.value(forHTTPHeaderField: "X-Nexus-Client-Platform") == "ios"
                  && sent.value(forHTTPHeaderField: "X-Nexus-App-Build") == "1"
                  && sent.value(forHTTPHeaderField: "X-Nexus-App-Version") == "0.0.0-fixture"
                  && sent.value(forHTTPHeaderField: "X-Nexus-Contract-ID") == "nexus-native-backend-delta/1", "required client metadata absent")

        // Durable login retains its distinct owner while using flow callbacks.
        let durable = try request(context: .durableFlow)
        let durableSuccess = try await execute(.response(200, [:], [Data("{}".utf8)]), request: durable)
        struct DurableCallback: Decodable { let action: String; let now_ms: UInt64; let ticket: NexusAuthHTTPTicket }
        let durableCallback = try JSONDecoder().decode(DurableCallback.self, from: durableSuccess.rustAction())
        try check(durableSuccess.ownerContext == .durableFlow && durableCallback.action == "receive"
                  && durableCallback.ticket == durable.ticket && durableCallback.now_ms == time.monotonicMS,
                  "durable flow callback owner or clock changed")
        let durableUnknown = try await execute(.failure(.networkConnectionLost), request: durable)
        try unknown(durableUnknown, .network, durable)
        let unknownCallback = try JSONDecoder().decode(DurableCallback.self, from: durableUnknown.rustAction())
        try check(durableUnknown.ownerContext == .durableFlow && unknownCallback.now_ms == time.monotonicMS,
                  "durable unknown callback lost clock or owner")

        struct Callback: Decodable {
            let action: String; let ticket: NexusAuthHTTPTicket; let status: UInt16
            let retry_after: [String]; let received_unix_ms: UInt64; let now_ms: UInt64
        }
        let rate = try await execute(.response(429, ["Retry-After": "60"], [Data("{}".utf8)]), request: original)
        let callback = try JSONDecoder().decode(Callback.self, from: rate.rustAction())
        try check(callback.action == "receive" && callback.ticket == original.ticket && callback.status == 429,
                  "typed HTTP callback identity")
        try check(callback.retry_after == ["60"] && callback.received_unix_ms == time.unixMS && callback.now_ms == time.monotonicMS,
                  "RetryAfter or clocks narrowed")
        let excessiveHeader = try await execute(.response(429, ["Retry-After": String(repeating: "9", count: 129)], []), request: original)
        try check(excessiveHeader.retryAfter == [""], "invalid RetryAfter became absent")

        for status in [201, 204, 301, 302, 303, 307, 308, 401, 403, 404] {
            try unknown(await execute(.response(status, [:], []), request: original), .unexpectedStatus, original)
            try check(FakeHTTP.fixture.captured.count == 1, "ambiguous response retried")
        }
        let redirected = try await execute(.redirect, request: original)
        try unknown(redirected, .redirected, original)
        try check(redirected.control == nil, "redirect fabricated update control")
        try check(FakeHTTP.fixture.captured.count == 1, "redirect followed")
        try unknown(await execute(.nonHTTP, request: original), .nonHTTP, original)
        try unknown(await execute(.unexpectedURL(200), request: original), .unexpectedURL, original)
        let foreignUpdate = try await execute(.unexpectedURL(426), request: original)
        try unknown(foreignUpdate, .unexpectedURL, original)
        try check(foreignUpdate.control == nil, "untrusted origin fabricated update control")
        let falseFlag = try await execute(.response(200, [:], [Data("{\"upgradeRequired\":true}".utf8)]), request: original)
        try check(falseFlag.control == nil, "body flag fabricated update control")
        for plan in [Plan.response(426, [:], []), .response(426, ["Content-Length": "999999"], [Data(repeating: 65, count: 128 * 1024 + 1)])] {
            let update = try await execute(plan, request: original)
            try unknown(update, .unexpectedStatus, original)
            try check(update.control == .upgradeRequired && update.ownerContext == original.ownerContext, "trusted 426 control lost")
            try check(FakeHTTP.fixture.captured.count == 1, "426 automatically retried")
        }
        // Foundation may coalesce URLProtocol's headers+error before delivering
        // headers at all. Exercise the *observed-header* sequence directly on
        // production delegate methods, with an unresumed task and no network.
        let lateCallbacks = try executor().testingTrusted426ThenLateCallbacks(original, clock: { time })
        guard let atHeaders = lateCallbacks.atHeaders, let afterLateCallbacks = lateCallbacks.afterLateCallbacks else {
            throw CheckFailure.failed("trusted 426 was not finalized at headers")
        }
        try unknown(atHeaders, .unexpectedStatus, original)
        try unknown(afterLateCallbacks, .unexpectedStatus, original)
        try check(atHeaders.control == .upgradeRequired && afterLateCallbacks.control == .upgradeRequired
                  && atHeaders.ownerContext == original.ownerContext && afterLateCallbacks.ownerContext == original.ownerContext
                  && atHeaders.completedAt.monotonicMS == afterLateCallbacks.completedAt.monotonicMS
                  && atHeaders.completedAt.unixMS == afterLateCallbacks.completedAt.unixMS,
                  "late body/network/cancellation replaced verified update control")
        try unknown(await execute(.response(200, [:], [Data(repeating: 65, count: 128 * 1024), Data([66])]), request: original), .responseTooLarge, original)
        try unknown(await execute(.response(200, ["Content-Length": "131073"], []), request: original), .responseTooLarge, original)
        let exactlyBounded = try await execute(.response(200, [:], [Data(repeating: 65, count: 128 * 1024)]), request: original)
        try check(exactlyBounded.body.count == 128 * 1024 && exactlyBounded.unknownReason == nil, "exact body bound rejected")
        try unknown(await execute(.failure(.networkConnectionLost), request: original), .network, original)
        try check(FakeHTTP.fixture.captured.count == 1, "network failure automatically retried")
        try unknown(await execute(.failure(.timedOut), request: original), .timeout, original)
        FakeHTTP.fixture.reset(.wait)
        let deadline = try executor(timeout: 1)
        try unknown(await deadline.execute(original, clock: { time }), .timeout, original)
        try check(FakeHTTP.fixture.captured.count == 1, "silent deadline retried request")

        FakeHTTP.fixture.reset(.wait)
        let transport = try executor()
        let cancelled = Task { await transport.execute(original, clock: { time }) }
        for _ in 0..<1_000 where FakeHTTP.fixture.captured.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        try check(FakeHTTP.fixture.captured.count == 1, "cancel fixture did not start")
        cancelled.cancel()
        try unknown(await cancelled.value, .cancelled, original)
        try check(FakeHTTP.fixture.captured.count == 1, "cancel automatically retried")

        _ = try await execute(.response(200, ["Set-Cookie": "fixture=private; Secure; Path=/"], []), request: original)
        _ = try await execute(.response(200, [:], []), request: original)
        try check(FakeHTTP.fixture.captured[0].value(forHTTPHeaderField: "Cookie") == nil, "response cookie persisted")

        var get = Effect()
        get.ticket = NexusAuthHTTPTicket(owner: original.ticket.owner, generation: original.ticket.generation,
                                       sequence: original.ticket.sequence, kind: "current_user")
        get.method = "GET"; get.path = "/users/me"; get.bearer = "synthetic-access-private"; get.body = []
        let identity = try request(get)
        let got = try await execute(.response(200, [:], []), request: identity)
        try check(FakeHTTP.fixture.captured[0].value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-access-private", "GET authorization missing")
        try check(!String(describing: identity).contains("synthetic") && !String(reflecting: got).contains("synthetic"), "secret in diagnostics")

        for path in ["/api/verify-code", "https://other.invalid/verify-code", "//other.invalid", "/verify-code?token=private", "/verify-code#private", "/../verify-code", "/verify-code/"] {
            var bad = Effect(); bad.path = path
            do { _ = try request(bad); throw CheckFailure.failed("unsafe endpoint accepted") }
            catch NexusAuthHTTPError.invalidEffect { }
        }
        var bad = get; bad.bearer = "private\r\nInjected: value"
        do { _ = try request(bad); throw CheckFailure.failed("header injection accepted") }
        catch NexusAuthHTTPError.invalidEffect { }
        bad = Effect(); bad.method = "GET"
        do { _ = try request(bad); throw CheckFailure.failed("method mismatch accepted") }
        catch NexusAuthHTTPError.invalidEffect { }
        let raw = try JSONEncoder().encode(Effect())
        let extra = Data("{\"url\":\"https://evil.invalid\",".utf8) + raw.dropFirst()
        do { _ = try NexusAuthHTTPRequest(effectJSON: extra, ownerContext: .flow); throw CheckFailure.failed("unknown request field accepted") }
        catch NexusAuthHTTPError.invalidEffect { }
        for duplicate in [Data("{\"method\":\"POST\",".utf8) + raw.dropFirst(),
                          Data("{\"meth\\u006fd\":\"POST\",".utf8) + raw.dropFirst()] {
            do { _ = try NexusAuthHTTPRequest(effectJSON: duplicate, ownerContext: .flow); throw CheckFailure.failed("duplicate request field accepted") }
            catch NexusAuthHTTPError.invalidEffect { }
        }
        bad = Effect(); bad.body = Array("{\"code\":\"001234\",\"code\":\"000000\"}".utf8)
        do { _ = try request(bad); throw CheckFailure.failed("duplicate request body key accepted") }
        catch NexusAuthHTTPError.invalidEffect { }
        for (build, version): (UInt64, String) in [(0, "1.0"), (1, "bad\r\nheader"), (1, String(repeating: "a", count: 65))] {
            do { _ = try NexusAuthHTTPClient(build: build, version: version); throw CheckFailure.failed("invalid client metadata accepted") }
            catch NexusAuthHTTPError.invalidConfiguration { }
        }
        var refresh = Effect()
        refresh.ticket = NexusAuthHTTPTicket(owner: original.ticket.owner, generation: original.ticket.generation,
                                            sequence: original.ticket.sequence, kind: "refresh")
        refresh.path = "/refresh-token"; refresh.body = Array("{\"refresh_token\":\"synthetic-fixture\"}".utf8)
        struct ActionName: Decodable { let action: String }
        for context in [NexusAuthOwnerContext.flow, .session] {
            let refreshing = try request(refresh, context: context)
            let response = try await execute(.response(200, [:], []), request: refreshing)
            let callback = try JSONDecoder().decode(ActionName.self, from: response.rustAction())
            try check(response.ownerContext == context && callback.action == (context == .flow ? "receive" : "receive_refresh"), "refresh owner callback misrouted")
            let update = try await execute(.response(426, [:], []), request: refreshing)
            try unknown(update, .unexpectedStatus, refreshing)
            try check(update.control == .upgradeRequired && update.ownerContext == context && update.ticket == refreshing.ticket,
                      "426 changed refresh owner or ticket")
        }
        do { _ = try request(Effect(), context: .session); throw CheckFailure.failed("session accepted non-refresh effect") }
        catch NexusAuthHTTPError.invalidEffect { }
    }
}
