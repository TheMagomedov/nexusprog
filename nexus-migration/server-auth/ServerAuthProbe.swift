import Foundation

private enum ProbeError: Error { case failed(String) }
private func require(_ condition: @autoclosure () -> Bool, _ label: String) throws {
    if !condition() { throw ProbeError.failed(label) }
}

private struct Action: Encodable {
    let action: String
    var email: String? = nil
    var mode: String? = nil
    var code: String? = nil
    var ticket: NexusAuthTicket? = nil
    var credentials_ticket: NexusAuthTicket? = nil
    var status: UInt16? = nil
    var body: [UInt8]? = nil
    var retry_after: [String]? = nil
    var received_unix_ms: UInt64? = nil
    var now_ms: UInt64? = nil
    var expected_revision: UInt64? = nil
    var revision: UInt64? = nil
    var committed_bytes: [UInt8]? = nil
}

private struct Effect: Decodable {
    let kind: String
    let ticket: NexusAuthTicket?
    let method: String?
    let path: String?
    let bearer: String?
    let body: [UInt8]?
    let account_id: String?
    let expected_revision: UInt64?
    let revision: UInt64?
    let state: String?
    let write_id: String?
    let bytes: [UInt8]?
}

private struct Response: Decodable {
    struct Result: Decodable { let effect: Effect? }
    let result: Result?
}
private struct Observation {
    let reply: NexusAuthReply
    let effect: Effect?
}

private let alice = "7ffb69b0-5f36-4a13-b71f-3ab1247890ef"
private let bob = "ae08ab27-f4be-4c98-8cc8-37be6238dbaa"
private let generation: UInt64 = 18_446_744_073_709_551_614
private let initialRevision: UInt64 = 9_007_199_254_740_993

private func call(_ bridge: NexusServerAuth, _ name: String,
                  _ configure: (inout Action) -> Void = { _ in }) async throws -> Observation {
    var action = Action(action: name)
    configure(&action)
    let reply = try await bridge.call(action: JSONEncoder().encode(action))
    try require(reply.protocolFailure == nil, "unexpected protocol failure")
    let decoded = try JSONDecoder().decode(Response.self, from: reply.raw)
    return Observation(reply: reply, effect: decoded.result?.effect)
}

private func expected(_ observed: Observation, _ kind: String) throws -> Effect {
    guard observed.reply.failure == nil, let effect = observed.effect, effect.kind == kind else {
        throw ProbeError.failed("missing expected effect: " + kind)
    }
    return effect
}

private func ticket(_ effect: Effect) throws -> NexusAuthTicket {
    guard let ticket = effect.ticket, ticket.owner.count == 32 else { throw ProbeError.failed("missing exact ticket") }
    try require(ticket.generation == generation, "UInt64 generation narrowed")
    return ticket
}

private func bytes(_ effect: Effect) throws -> [UInt8] {
    guard let bytes = effect.bytes, let revision = effect.revision, let expected = effect.expected_revision,
          revision == expected + 1, effect.write_id?.count == 64 else { throw ProbeError.failed("missing owned vault identity") }
    return bytes
}

private func receive(_ bridge: NexusServerAuth, _ ticket: NexusAuthTicket, body: Data,
                     now: UInt64, session: Bool = false, status: UInt16 = 200,
                     retry: [String] = []) async throws -> Observation {
    try await call(bridge, session ? "receive_refresh" : "receive") {
        $0.ticket = ticket; $0.status = status; $0.body = Array(body)
        $0.retry_after = retry; $0.now_ms = now
    }
}

private func tokenBody(_ account: String, _ suffix: String = "fixture") -> Data {
    struct Body: Encodable {
        let is_new = false
        let user_id: String
        let access_token: String
        let refresh_token: String
    }
    return try! JSONEncoder().encode(Body(user_id: account, access_token: "access-" + suffix,
                                         refresh_token: "refresh-" + suffix))
}

/// Synthetic login requests only. No HTTP executor is installed in this probe.
private func loginCandidate(_ account: String, profileBody: Data? = nil) async throws -> (NexusServerAuth, Effect) {
    let opening = try await NexusServerAuth.openFlow(generation: generation)
    guard let bridge = opening.bridge else { throw ProbeError.failed("flow did not open") }
    try require(opening.reply.state?.stage == "idle", "initial flow state")
    let send = try expected(await call(bridge, "send_code") {
        $0.email = "nexus-auth-fixture@example.invalid"; $0.mode = "sign_in"; $0.now_ms = 100
    }, "request")
    try require(send.path == "/send-code", "wrong send-code request")
    let sent = try await receive(bridge, ticket(send), body: Data("{\"ttl\":300}".utf8), now: 110)
    _ = try expected(sent, "awaiting_code")
    let verify = try expected(await call(bridge, "verify_code") { $0.code = "001234"; $0.now_ms = 111 }, "request")
    struct VerifyBody: Decodable { let code: String }
    let verifyBody = try JSONDecoder().decode(VerifyBody.self, from: Data(verify.body ?? []))
    try require(verifyBody.code == "001234", "leading-zero OTP changed")
    let read = try expected(await receive(bridge, ticket(verify), body: tokenBody(account), now: 120), "request")
    try require(read.path == "/users/me" && read.method == "GET" && read.bearer == "access-fixture", "identity read missing")
    let bound = try await receive(bridge, ticket(read), body: profileBody ?? Data("{\"id\":\"\(account)\"}".utf8), now: 121)
    let candidate = try expected(bound, "credentials_ready")
    try require(candidate.account_id == account, "candidate bound to wrong account")
    try require(bound.reply.state?.stage == "awaiting_vault_commit", "published login before vault commit")
    try require(!bound.reply.raw.contains(Data("access-fixture".utf8)) && !bound.reply.raw.contains(Data("refresh-fixture".utf8)), "candidate exposed secrets")
    try require(!String(describing: bound.reply).contains("fixture"), "reply diagnostics exposed secrets")
    let write = try expected(await call(bridge, "prepare_credentials_write") { $0.expected_revision = initialRevision }, "persist_vault")
    try require(write.expected_revision == initialRevision && write.revision == initialRevision + 1, "UInt64 revision narrowed")
    _ = try bytes(write)
    return (bridge, write)
}

private func restore(_ account: String, _ record: Effect) async throws -> NexusServerAuth {
    let opening = try await NexusServerAuth.restoreSession(accountID: account,
        expectedRevision: record.revision!, generation: generation,
        vaultBytes: Data(try bytes(record)), nowMS: 150)
    guard let bridge = opening.bridge, opening.reply.failure == nil else { throw ProbeError.failed("session restore failed") }
    return bridge
}

private func acknowledge(_ bridge: NexusServerAuth, _ write: Effect, session: Bool) async throws -> Observation {
    let exactTicket = try ticket(write), readback = try bytes(write)
    return try await call(bridge, session ? "vault_committed" : "credentials_committed") {
        $0.ticket = exactTicket; $0.committed_bytes = readback
        if !session { $0.revision = write.revision }
    }
}

/// All requests in this narrow HTTP/ABI check are intercepted, even if a bad
/// implementation attempted an alternate destination. No live networking.
private final class FlowRefreshHTTPFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard request.url?.absoluteString == "https://api.nexus-corp.ru/api/refresh-token",
              request.httpMethod == "POST" else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: tokenBody(alice, "flow-refresh"))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}

private final class UpgradeRequiredHTTPFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 426, httpVersion: "HTTP/1.1", headerFields: [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}

private func upgradeRequiredCallback(_ bridge: NexusServerAuth, requestEffect: NexusAuthReply, now: UInt64) async throws -> NexusAuthReply {
    let request = try NexusAuthHTTPRequest(replyJSON: requestEffect.raw, ownerContext: bridge.ownerContext)
    let http = try NexusAuthHTTPExecutor(client: NexusAuthHTTPClient(build: 1, version: "0.0.0-abi-fixture"),
                                        testingProtocols: [UpgradeRequiredHTTPFixture.self])
    let result = await http.execute(request) { NexusAuthHTTPTime(monotonicMS: now, unixMS: 1_793_892_374_000) }
    try require(result.control == .upgradeRequired && result.unknownReason != nil && result.status == nil,
                "426 lost safe update control or implied acceptance")
    try require(result.ticket == request.ticket && result.ownerContext == bridge.ownerContext, "426 callback identity changed")
    // The future application driver must latch its update relay at this point.
    // This isolated probe only verifies the unchanged conservative Rust callback.
    return try await bridge.call(action: result.rustAction())
}

private func verifyFlowUpgradeRequiredHTTPBridge() async throws {
    let opening = try await NexusServerAuth.openFlow(generation: generation)
    guard let bridge = opening.bridge else { throw ProbeError.failed("426 flow did not open") }
    let send = try expected(await call(bridge, "send_code") {
        $0.email = "nexus-upgrade-abi@example.invalid"; $0.mode = "sign_in"; $0.now_ms = 100
    }, "request")
    _ = try await receive(bridge, ticket(send), body: Data("{\"ttl\":300}".utf8), now: 110)
    let verify = try await call(bridge, "verify_code") { $0.code = "001234"; $0.now_ms = 111 }
    _ = try expected(verify, "request")
    let unknown = try await upgradeRequiredCallback(bridge, requestEffect: verify.reply, now: 120)
    try require(unknown.state?.stage == "needs_new_code" && unknown.failure?.code == "unknown_outcome_needs_new_code", "426 allowed OTP reuse")
    let retry = try await call(bridge, "verify_code") { $0.code = "001234"; $0.now_ms = 121 }
    try require(retry.reply.failure?.code == "invalid_transition" && retry.effect == nil, "426 retried OTP automatically")
    try await bridge.close()
}

private func verifySessionUpgradeRequiredHTTPBridge(_ ready: Effect) async throws {
    let bridge = try await restore(alice, ready)
    let intent = try expected(await call(bridge, "begin_refresh") { $0.now_ms = 250 }, "persist_vault")
    let sent = try await acknowledge(bridge, intent, session: true)
    _ = try expected(sent, "request")
    let unknown = try await upgradeRequiredCallback(bridge, requestEffect: sent.reply, now: 260)
    try require(unknown.state?.stage == "needs_authentication" && unknown.state?.revision == intent.revision,
                "426 changed persisted rotation revision")
    let pending = try await call(bridge, "pending_vault_write")
    try require(pending.effect == nil, "426 manufactured credential revocation")
    let retry = try await call(bridge, "begin_refresh") { $0.now_ms = 261 }
    try require(retry.reply.failure?.code == "reauthentication_required" && retry.effect == nil, "426 replayed refresh token")
    let restarted = try await restore(alice, intent)
    let restartRead = try await call(restarted, "read")
    try require(restartRead.reply.state?.revision == intent.revision && restartRead.reply.state?.stage == "needs_authentication",
                "426 restart revived unknown rotation")
    try await restarted.close()
    try await bridge.close()
}

private func verifyFlowRefreshHTTPBridge() async throws {
    let opening = try await NexusServerAuth.openFlow(generation: generation)
    guard let bridge = opening.bridge else { throw ProbeError.failed("HTTP flow bridge did not open") }
    let send = try expected(await call(bridge, "send_code") {
        $0.email = "nexus-http-abi@example.invalid"; $0.mode = "sign_in"; $0.now_ms = 100
    }, "request")
    _ = try await receive(bridge, ticket(send), body: Data("{\"ttl\":300}".utf8), now: 110)
    let verify = try expected(await call(bridge, "verify_code") { $0.code = "001234"; $0.now_ms = 111 }, "request")
    let initialRead = try expected(await receive(bridge, ticket(verify), body: tokenBody(alice), now: 120), "request")
    let refresh = try await receive(bridge, ticket(initialRead), body: Data("{}".utf8), now: 121, status: 401)
    _ = try expected(refresh, "request")
    let request = try NexusAuthHTTPRequest(replyJSON: refresh.reply.raw, ownerContext: bridge.ownerContext)
    try require(request.ownerContext == .flow && request.ticket.kind == "refresh", "flow refresh owner context lost")
    let http = try NexusAuthHTTPExecutor(client: NexusAuthHTTPClient(build: 1, version: "0.0.0-abi-fixture"),
                                         testingProtocols: [FlowRefreshHTTPFixture.self])
    let result = await http.execute(request) { NexusAuthHTTPTime(monotonicMS: 122, unixMS: 1_793_892_374_000) }
    try require(result.unknownReason == nil && result.status == 200, "fake refresh HTTP failed")
    let reply = try await bridge.call(action: result.rustAction())
    let decoded = try JSONDecoder().decode(Response.self, from: reply.raw)
    let read = try expected(Observation(reply: reply, effect: decoded.result?.effect), "request")
    try require(read.path == "/users/me" && read.bearer == "access-flow-refresh", "AuthFlow refresh callback used session action")
    let candidate = try await receive(bridge, ticket(read), body: Data("{\"id\":\"\(alice)\"}".utf8), now: 123)
    _ = try expected(candidate, "credentials_ready")
    try require(candidate.reply.state?.stage == "awaiting_vault_commit", "flow refresh bypassed vault gate")
    try await bridge.close()
}

private func fetchProfile(_ bridge: NexusServerAuth, _ write: Effect) async throws -> (NexusAuthBoundProfile, Data) {
    let credentials = try ticket(write)
    let observed = try await call(bridge, "profile_capture") { $0.credentials_ticket = credentials }
    try require(observed.reply.failure == nil, "profile getter failed")
    let profile = try NexusAuthBoundProfile(replyJSON: observed.reply.raw, expectedAccountID: alice,
                                           expectedCredentialsTicket: credentials, ownerContext: bridge.ownerContext)
    return (profile, observed.reply.raw)
}

private func rejectsProfile(_ raw: Data, _ expected: NexusAuthTicket, account: String = alice,
                            owner: NexusAuthOwnerContext = .flow) throws {
    do {
        _ = try NexusAuthBoundProfile(replyJSON: raw, expectedAccountID: account,
                                     expectedCredentialsTicket: expected, ownerContext: owner)
        throw ProbeError.failed("unsafe profile reply was accepted")
    } catch is NexusAuthProfileError { }
}

/// Real ABI all-field and presence round trips, plus malformed *adapter input*
/// negatives. No JSONSerialization/NSNumber pass can narrow the UInt64 tickets.
private func verifyProfileBridge() async throws {
    let full = Data("""
        {"id":"\(alice)","display_name":"Имя 👨‍💻","email":"profile@example.invalid",
        "username":"fixture_name","avatar_url":"../avatar?q=1","bio":"Profile bio",
        "created_at":"2024-02-29t12:34:56.123456789123-00:00","is_online":false,"status":"",
        "local_name":"Local name","last_seen":"legacy opaque timestamp","is_blocked":true,"blocked_me":false,
        "access_token":"UNKNOWN_PROFILE_SECRET_MUST_NOT_ESCAPE","unknown":{"private":"ignored"}}
        """.utf8)
    let (bridge, write) = try await loginCandidate(alice, profileBody: full)
    let credentials = try ticket(write)
    let (capture, raw) = try await fetchProfile(bridge, write)
    try require(capture.stage == .awaitingVaultCommit && capture.credentialsTicket == credentials, "profile staging binding")
    try require(capture.currentUserTicket.kind == "current_user" && capture.currentUserTicket.generation == generation &&
                capture.currentUserTicket.sequence == credentials.sequence, "profile CurrentUser binding")
    guard case let .available(profile) = capture.result else { throw ProbeError.failed("full profile unavailable") }
    try require(profile.accountID == alice && profile.displayName == "Имя 👨‍💻", "profile identity/name lost")
    try require(profile.email == .value("profile@example.invalid") && profile.username == .value("fixture_name"), "profile account fields lost")
    try require(profile.avatarURL == .value("../avatar?q=1") && profile.bio == .value("Profile bio"), "profile strings normalized")
    try require(profile.createdAt == .value("2024-02-29t12:34:56.123456789123-00:00") && profile.isOnline == .value(false) && profile.status == .value(""), "profile date/default loss")
    try require(profile.compatibility.localName == .value("Local name") && profile.compatibility.lastSeen == .value("legacy opaque timestamp") &&
                profile.compatibility.isBlocked == .value(true) && profile.compatibility.blockedMe == .value(false), "profile compatibility loss")
    try require(!raw.contains(Data("UNKNOWN_PROFILE_SECRET_MUST_NOT_ESCAPE".utf8)) && !raw.contains(Data("ignored".utf8)), "unknown profile field exported")
    let diagnostics = String(describing: capture) + String(reflecting: capture) + String(describing: profile) +
        String(reflecting: profile.compatibility) + String(reflecting: profile.email) + String(reflecting: capture.result)
    try require(!diagnostics.contains("Имя") && !diagnostics.contains("profile@example.invalid") && !diagnostics.contains(alice), "profile debug leaked PII")

    try rejectsProfile(raw, credentials, account: bob)
    try rejectsProfile(raw, credentials, owner: .session)
    for wrong in [NexusAuthTicket(owner: Array(repeating: 0, count: 32), generation: credentials.generation, sequence: credentials.sequence, kind: credentials.kind),
                  NexusAuthTicket(owner: credentials.owner, generation: credentials.generation - 1, sequence: credentials.sequence, kind: credentials.kind),
                  NexusAuthTicket(owner: credentials.owner, generation: credentials.generation, sequence: credentials.sequence + 1, kind: credentials.kind),
                  capture.currentUserTicket] {
        try rejectsProfile(raw, wrong)
    }
    let text = String(decoding: raw, as: UTF8.self)
    let mutations: [(String, String)] = [
        ("\"version\":1", "\"version\":1,\"version\":1"),
        ("\"version\":1", "\"version\":1,\"ver\\u0073ion\":1"),
        ("\"presence\":\"value\"", "\"presence\":\"missing\""),
        ("\"presence\":\"value\"", "\"presence\":\"other\""),
        ("\"value\":false", "\"value\":0"),
        ("\"kind\":\"current_user\"", "\"kind\":\"refresh\""),
        ("\"stage\":\"awaiting_vault_commit\"", "\"stage\":\"loading_current_user\""),
        ("\"failure\":null", "\"failure\":{\"code\":\"stale_response\"}"),
        ("\"issue\":null", "\"issue\":{\"field\":\"display_name\",\"reason\":\"missing_required\"}"),
        ("\"display_name\":", "\"access_token\":\"hidden\",\"display_name\":")
    ]
    for (from, to) in mutations {
        try require(text.contains(from), "profile negative fixture missed target")
        try rejectsProfile(Data(text.replacingOccurrences(of: from, with: to).utf8), credentials)
    }
    try rejectsProfile(Data(raw.dropLast()), credentials)
    try rejectsProfile(Data(repeating: 32, count: NexusAuthBoundProfile.maximumReplyBytes + 1), credentials)

    let (sibling, siblingWrite) = try await loginCandidate(alice, profileBody: full)
    let stale = try await call(bridge, "profile_capture") { $0.credentials_ticket = siblingWrite.ticket }
    try require(stale.reply.failure?.code == "stale_response", "foreign profile ticket accepted by Rust")
    try rejectsProfile(stale.reply.raw, credentials)
    let failedCommit = try await call(bridge, "credentials_committed") {
        $0.ticket = credentials; $0.revision = write.revision; $0.committed_bytes = siblingWrite.bytes
    }
    try require(failedCommit.reply.failure?.code == "vault_binding_mismatch", "profile fixture accepted wrong vault")
    let (retained, _) = try await fetchProfile(bridge, write)
    try require(retained == capture, "failed vault ack changed profile")
    _ = try await acknowledge(bridge, write, session: false)
    let (authenticated, authenticatedRaw) = try await fetchProfile(bridge, write)
    try require(authenticated.stage == .authenticated && authenticated.result == capture.result &&
                authenticated.credentialsTicket == capture.credentialsTicket, "committed profile changed")
    let authText = String(decoding: authenticatedRaw, as: UTF8.self)
    try rejectsProfile(Data(authText.replacingOccurrences(of: "\"account_id\":\"\(alice)\"", with: "\"account_id\":\"\(bob)\"").utf8), credentials)
    for actor in [bridge, sibling] { try await actor.close() }

    let nullable = Data("""
        {"id":"\(alice)","display_name":"","email":null,"username":null,"avatar_url":null,
        "bio":null,"created_at":null,"is_online":null,"local_name":null,"last_seen":null,"is_blocked":null,"blocked_me":null}
        """.utf8)
    let minimal = Data("{\"id\":\"\(alice)\",\"display_name\":\"Minimal\"}".utf8)
    for (body, expectNull) in [(nullable, true), (minimal, false)] {
        let (flow, write) = try await loginCandidate(alice, profileBody: body)
        let (bound, _) = try await fetchProfile(flow, write)
        guard case let .available(p) = bound.result else { throw ProbeError.failed("nullable/missing profile unavailable") }
        let string: NexusProfileField<String> = expectNull ? .null : .missing
        let boolean: NexusProfileField<Bool> = expectNull ? .null : .missing
        try require(p.email == string && p.username == string && p.avatarURL == string && p.bio == string &&
                    p.createdAt == string && p.compatibility.localName == string && p.compatibility.lastSeen == string,
                    "missing/null string fields collapsed")
        try require(p.isOnline == boolean && p.compatibility.isBlocked == boolean && p.compatibility.blockedMe == boolean &&
                    p.status == .missing, "missing/null bool or nonnullable status collapsed")
        try await flow.close()
    }
    let cases: [(Data, NexusAuthProfileIssue.Field, NexusAuthProfileIssue.Reason)] = [
        (Data("{\"id\":\"\(alice)\"}".utf8), .displayName, .missingRequired),
        (Data("{\"id\":\"\(alice)\",\"display_name\":null}".utf8), .displayName, .nullNotAllowed),
        (Data("{\"id\":\"\(alice)\",\"display_name\":\"x\",\"created_at\":\"yesterday\"}".utf8), .createdAt, .invalidDateTime)
    ]
    for (body, field, reason) in cases {
        let (flow, write) = try await loginCandidate(alice, profileBody: body)
        let (capture, _) = try await fetchProfile(flow, write)
        guard case let .unavailable(issue) = capture.result else { throw ProbeError.failed("invalid profile fabricated values") }
        try require(issue.field == field && issue.reason == reason, "profile issue codes changed")
        _ = try await acknowledge(flow, write, session: false)
        let (after, _) = try await fetchProfile(flow, write)
        try require(after.stage == .authenticated && after.result == capture.result, "profile issue destroyed valid credentials")
        try await flow.close()
    }
}

@main private struct ServerAuthProbe {
    static func main() async {
        do {
            try await verify()
            print("PASS: isolated Swift → C → Rust auth; exact UInt64, owned vault readback, rotation/restart/account fences")
        } catch {
            // Never print response data, decoded effects, credentials or bodies.
            if case let ProbeError.failed(label) = error { print("FAIL: " + label) }
            else { print("FAIL: auth bridge rejected an unexpected transition") }
            Foundation.exit(1)
        }
    }

    static func verify() async throws {
        try await verifyProfileBridge()
        try await verifyFlowRefreshHTTPBridge()
        try await verifyFlowUpgradeRequiredHTTPBridge()
        let (login, ready) = try await loginCandidate(alice)
        let (otherLogin, otherReady) = try await loginCandidate(alice)
        try require(ready.write_id != otherReady.write_id && ready.bytes != otherReady.bytes, "independent writes share identity")
        let readyTicket = try ticket(ready)
        let wrongReadback = try await call(login, "credentials_committed") {
            $0.ticket = readyTicket; $0.revision = ready.revision; $0.committed_bytes = otherReady.bytes
        }
        try require(wrongReadback.reply.failure?.code == "vault_binding_mismatch" && wrongReadback.reply.state?.stage == "awaiting_vault_commit", "foreign readback authenticated login")
        let rebased = try await call(login, "prepare_credentials_write") { $0.expected_revision = initialRevision + 1 }
        try require(rebased.reply.failure?.code == "vault_binding_mismatch", "pending write silently rebased")
        let loggedIn = try await acknowledge(login, ready, session: false)
        try require(loggedIn.reply.failure == nil && loggedIn.reply.state?.stage == "authenticated", "exact login readback failed")
        try await login.close()
        try await otherLogin.close()

        let session = try await restore(alice, ready)
        let sibling = try await restore(alice, ready)
        for action in ["pending_write", "pending_readback_committed", "request_cancel"] {
            do {
                _ = try await session.call(action: Data("{\"action\":\"\(action)\"}".utf8))
                throw ProbeError.failed("durable-flow action entered an account session")
            } catch NexusAuthBridgeError.invalidAction { }
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    let read = try await call(session, "read")
                    try require(read.reply.state?.stage == "ready", "serialized concurrent read changed session")
                }
            }
            try await group.waitForAll()
        }
        let intent = try expected(await call(session, "begin_refresh") { $0.now_ms = 200 }, "persist_vault")
        let siblingIntent = try expected(await call(sibling, "begin_refresh") { $0.now_ms = 200 }, "persist_vault")
        try require(intent.state == "rotation_pending" && intent.ticket?.kind == "persist_refresh_intent", "HTTP escaped before durable intent")
        try require(intent.ticket?.owner != siblingIntent.ticket?.owner, "restored instances reused nonce")
        try require(intent.write_id != siblingIntent.write_id && intent.bytes != siblingIntent.bytes, "CAS intent identity collision")
        let intentTicket = try ticket(intent)
        let incorrectAck = try await call(session, "vault_committed") {
            $0.ticket = intentTicket; $0.committed_bytes = siblingIntent.bytes
        }
        try require(incorrectAck.reply.failure?.code == "vault_binding_mismatch" && incorrectAck.reply.state?.stage == "awaiting_intent_commit", "foreign CAS readback released HTTP")
        let request = try expected(await acknowledge(session, intent, session: true), "request")
        try require(request.path == "/refresh-token", "intent ACK did not release refresh")
        try await sibling.close()

        let pendingRestart = try await restore(alice, intent)
        let stopped = try await call(pendingRestart, "begin_refresh") { $0.now_ms = 200 }
        try require(stopped.reply.failure?.code == "reauthentication_required", "restart replayed uncertain rotation")
        let hidden = try expected(await call(pendingRestart, "access_token"), "access_token")
        try require(hidden.bearer == nil, "uncertain rotation exposed old access")
        try await pendingRestart.close()

        let (bobLogin, bobReady) = try await loginCandidate(bob)
        _ = try await acknowledge(bobLogin, bobReady, session: false)
        let bobSession = try await restore(bob, bobReady)
        let bobIntent = try expected(await call(bobSession, "begin_refresh") { $0.now_ms = 200 }, "persist_vault")
        let bobRequest = try expected(await acknowledge(bobSession, bobIntent, session: true), "request")
        let stale = try await receive(session, ticket(bobRequest), body: tokenBody(alice, "rotated"), now: UInt64.max, session: true)
        try require(stale.reply.failure?.code == "stale_response" && stale.reply.state?.stage == "refreshing", "cross-account callback mutated session")
        let rotated = try expected(await receive(session, ticket(request), body: tokenBody(alice, "rotated"), now: 210, session: true), "persist_vault")
        let beforeCommit = try expected(await call(session, "access_token"), "access_token")
        try require(beforeCommit.bearer == "access-fixture", "uncommitted rotated tokens became visible")
        _ = try expected(await acknowledge(session, rotated, session: true), "ready")
        let afterCommit = try expected(await call(session, "access_token"), "access_token")
        try require(afterCommit.bearer == "access-rotated", "committed rotated tokens missing")
        try await verifySessionUpgradeRequiredHTTPBridge(rotated)

        let revoked = try expected(await call(session, "begin_local_revocation") { $0.now_ms = 220 }, "persist_vault")
        try require(revoked.state == "revoked", "local revoke did not create tombstone")
        _ = try expected(await acknowledge(session, revoked, session: true), "reauthentication_required")
        let revokedRestart = try await restore(alice, revoked)
        let noCredentials = try expected(await call(revokedRestart, "access_token"), "access_token")
        try require(noCredentials.bearer == nil, "committed revocation resurrected credentials")

        for bridge in [session, bobLogin, bobSession, revokedRestart] { try await bridge.close() }
        let repeatedClose = try await session.close()
        try require(repeatedClose == nil, "close is not idempotent")
        do {
            _ = try await call(session, "read")
            throw ProbeError.failed("closed adapter accepted command")
        } catch NexusAuthBridgeError.closed { }
    }
}
