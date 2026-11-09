import Foundation

private enum Failure: Error { case failed(String), injected }
private func check(_ value: @autoclosure () throws -> Bool, _ label: String) throws {
    guard try value() else { throw Failure.failed(label) }
}
private let generation: UInt64 = 9_007_199_254_740_993
private let boot = Data(repeating: 29, count: 16)
private let account = "7ffb69b0-5f36-4a13-b71f-3ab1247890ef"
private let tokenReply = Data("{\"is_new\":false,\"access_token\":\"pending-synthetic-access\",\"refresh_token\":\"pending-synthetic-refresh\"}".utf8)

private final class Mutex: NexusVaultExclusion, @unchecked Sendable {
    private let lock = NSLock()
    func withExclusive<T>(_ body: () throws -> T) throws -> T { lock.lock(); defer { lock.unlock() }; return try body() }
}
private final class Backing: NexusVaultBacking, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [String: Data] = [:]
    private var failNextReadback = false
    private var failRead = false
    private var storeCount = 0
    var stores: Int { lock.withLock { storeCount } }
    func loseNextReadback() { lock.withLock { failNextReadback = true } }
    func read(key: String) throws -> Data? {
        try lock.withLock {
            if failRead { failRead = false; throw Failure.injected }
            return records[key]
        }
    }
    func store(key: String, bytes: Data, replacing: Bool) throws {
        try lock.withLock {
            try check(replacing == (records[key] != nil), "backing replace invariant")
            records[key] = bytes; storeCount += 1
            if failNextReadback { failNextReadback = false; failRead = true }
        }
    }
}
private struct Writer: Codable {
    let owner: [UInt8]
    let generation: UInt64
    let write_sequence: UInt64
    init(_ value: NexusPendingWriter) {
        owner = Array(value.owner); generation = value.generation; write_sequence = value.writeSequence
    }
}
private struct Action: Encodable {
    let action: String
    var email: String?; var mode: String?; var code: String?; var now_ms: UInt64?
    var ticket: NexusAuthTicket?; var credentials_ticket: NexusAuthTicket?
    var status: UInt16?; var body: [UInt8]?; var retry_after: [String]?
    var writer: Writer?; var write_id: String?; var committed_bytes: [UInt8]?; var outcome: String?
}
private struct Effect: Decodable {
    let kind: String
    let ticket: NexusAuthTicket?
    let credentials_ticket: NexusAuthTicket?
    let path: String?; let method: String?; let body: [UInt8]?; let bearer: String?
    let account_id: String?
}
private struct Wire: Decodable {
    struct Result: Decodable { let effect: Effect? }
    let result: Result?
}
private struct Observed {
    let reply: NexusAuthReply
    let effect: Effect?
}
private func observe(_ reply: NexusAuthReply) throws -> Observed {
    try check(reply.protocolFailure == nil, "unexpected protocol rejection")
    return Observed(reply: reply, effect: try JSONDecoder().decode(Wire.self, from: reply.raw).result?.effect)
}
private func call(_ bridge: NexusServerAuth, _ name: String, _ configure: (inout Action) -> Void = { _ in }) async throws -> Observed {
    var action = Action(action: name); configure(&action)
    return try observe(await bridge.call(action: JSONEncoder().encode(action)))
}
private func expected(_ value: Observed, _ kind: String) throws -> Effect {
    guard value.reply.failure == nil, let effect = value.effect, effect.kind == kind else {
        throw Failure.failed("expected effect " + kind + "; observed safe code " + (value.reply.failure?.code ?? value.effect?.kind ?? "none"))
    }
    return effect
}
private func receive(_ bridge: NexusServerAuth, _ request: Effect, _ body: Data, now: UInt64, status: UInt16 = 200) async throws -> Observed {
    guard let ticket = request.ticket else { throw Failure.failed("missing request ticket") }
    return try await call(bridge, "receive") { $0.ticket = ticket; $0.body = Array(body); $0.status = status; $0.retry_after = []; $0.now_ms = now }
}
private func ack(_ bridge: NexusServerAuth, _ write: NexusPendingVaultWrite, _ receipt: NexusPendingVaultReceipt) async throws -> Observed {
    try check(receipt.record.writeID == write.writeID && receipt.record.writer == write.writer && receipt.record.revision == write.revision,
              "platform receipt changed exact descriptor")
    return try await call(bridge, "pending_readback_committed") {
        $0.writer = Writer(write.writer); $0.write_id = write.writeID; $0.committed_bytes = Array(receipt.record.bytes)
    }
}
private struct Fixture {
    let scope: NexusPendingVaultScope
    let bridge: NexusServerAuth
    let backing: Backing
    let mutex: Mutex
    let vault: NexusPendingAuthVault
    init(_ identity: UInt8) async throws {
        scope = try NexusPendingVaultScope(flowID: Data(repeating: identity, count: 16))
        let opening = try await NexusServerAuth.openDurableFlow(flowID: scope.flowID, generation: generation, bootID: boot, nowMS: 0)
        guard let bridge = opening.bridge else { throw Failure.failed("durable flow did not open") }
        self.bridge = bridge
        try check(opening.reply.state?.stage == "idle" && bridge.ownerContext == .durableFlow, "durable opening state/context")
        backing = Backing(); mutex = Mutex(); vault = NexusPendingAuthVault(backing: backing, exclusion: mutex)
    }
    func write(_ observed: Observed, generation expectedGeneration: UInt64 = generation) throws -> NexusPendingVaultWrite {
        try NexusPendingVaultWrite(replyJSON: observed.reply.raw, expectedScope: scope,
                                  expectedGeneration: expectedGeneration, ownerContext: .durableFlow)
    }
    func persist(_ observed: Observed) async throws -> Observed {
        _ = try expected(observed, "persist_pending")
        let write = try write(observed); return try await ack(bridge, write, vault.commit(write))
    }
    func send() async throws -> Observed {
        try await call(bridge, "send_code") { $0.email = "pending-abi@example.invalid"; $0.mode = "sign_in"; $0.now_ms = 1 }
    }
    func readyCode() async throws {
        let sent = try expected(await persist(send()), "request")
        try check(sent.path == "/send-code", "wrong initial request")
        _ = try expected(await persist(receive(bridge, sent, Data("{\"ttl\":300}".utf8), now: 2)), "awaiting_code")
    }
    func verify() async throws -> Observed { try await call(bridge, "verify_code") { $0.code = "001234"; $0.now_ms = 3 } }
}

private func rejectAction(_ bridge: NexusServerAuth, _ action: String) async throws {
    do { _ = try await bridge.call(action: Data("{\"action\":\"\(action)\"}".utf8)); throw Failure.failed("cross-kind action admitted") }
    catch NexusAuthBridgeError.invalidAction { }
}
private func wireNegatives(_ observed: Observed, _ scope: NexusPendingVaultScope) throws {
    func reject(_ raw: Data, expectedScope: NexusPendingVaultScope = scope, expectedGeneration: UInt64 = generation,
                context: NexusAuthOwnerContext = .durableFlow) throws {
        do {
            _ = try NexusPendingVaultWrite(replyJSON: raw, expectedScope: expectedScope, expectedGeneration: expectedGeneration, ownerContext: context)
            throw Failure.failed("invalid descriptor wire accepted")
        } catch is NexusPendingWireError { }
    }
    try reject(observed.reply.raw, expectedScope: NexusPendingVaultScope(flowID: Data(repeating: 254, count: 16)))
    try reject(observed.reply.raw, expectedGeneration: generation + 1)
    try reject(observed.reply.raw, context: .flow)
    let original = String(decoding: observed.reply.raw, as: UTF8.self)
    for (old, new) in [("\"kind\":\"persist_pending\"", "\"kind\":\"persist_pending\",\"k\\u0069nd\":\"persist_pending\""),
                       ("\"namespace\":\"chat.nexus.pending-auth.v1\"", "\"namespace\":\"other\""),
                       ("\"writer\":{", "\"writer\":{\"unknown\":1,"),
                       ("\"expected_revision\":0", "\"expected_revision\":0.0"),
                       ("\"terminal_cancelled\":false", "\"terminal_cancelled\":null")] {
        try check(original.contains(old), "negative fixture target missing")
        try reject(Data(original.replacingOccurrences(of: old, with: new).utf8))
    }
    try reject(Data(repeating: 32, count: 2 * 1024 * 1024 + 1))
}

private func normalLoginAndAdoptionFence() async throws {
    let f = try await Fixture(1)
    let initial = try await f.send()
    _ = try expected(initial, "persist_pending")
    try check(initial.reply.state?.stage == "awaiting_pending_write" && initial.effect?.ticket == nil, "HTTP escaped before marker")
    try wireNegatives(initial, f.scope)
    let write = try f.write(initial)
    try check(write.writer.generation == generation && write.expectedRevision == 0 && write.revision == 1, "exact descriptor UInt64")
    let receipt = try f.vault.commit(write)
    let bad = try await call(f.bridge, "pending_readback_committed") {
        $0.writer = Writer(write.writer); $0.write_id = write.writeID; $0.committed_bytes = [123,125]
    }
    try check(bad.reply.failure != nil && bad.effect == nil, "corrupt readback released request")
    let sent = try expected(await ack(f.bridge, write, receipt), "request")
    let repeated = try await ack(f.bridge, write, receipt)
    try check(repeated.reply.failure?.code == "already_consumed" && repeated.effect == nil, "duplicate ACK replayed request")
    _ = try expected(await f.persist(receive(f.bridge, sent, Data("{\"ttl\":300}".utf8), now: 2)), "awaiting_code")
    let verification = try await f.verify(); let verifyWrite = try f.write(verification)
    try check(!verifyWrite.bytes.contains(Data("001234".utf8)), "OTP leaked into restart marker")
    let request = try expected(await f.persist(verification), "request")
    struct Code: Decodable { let code: String }
    try check(JSONDecoder().decode(Code.self, from: Data(request.body ?? [])).code == "001234", "leading-zero OTP narrowed")
    let accepted = try await receive(f.bridge, request, tokenReply, now: 4)
    let acceptedWrite = try f.write(accepted)
    try check(acceptedWrite.bytes.contains(Data("pending-synthetic-refresh".utf8)), "accepted credentials absent from durable checkpoint")
    let identity = try expected(await f.persist(accepted), "request")
    try check(identity.path == "/users/me" && identity.bearer == "pending-synthetic-access", "accepted tokens lost before identity read")
    let resolved = try await receive(f.bridge, identity, Data("{\"id\":\"\(account)\",\"display_name\":\"Synthetic\"}".utf8), now: 5)
    try check(resolved.reply.state?.stage == "awaiting_pending_write", "identity published before secure checkpoint")
    let adoption = try await f.persist(resolved)
    let effect = try expected(adoption, "adoption_required")
    try check(effect.account_id == account && adoption.reply.state?.stage == "adoption_required" && adoption.reply.state?.account_id == nil,
              "account activated without separate adoption")
    guard let ticket = effect.credentials_ticket else { throw Failure.failed("missing adoption ticket") }
    let capture = try await call(f.bridge, "profile_capture") { $0.credentials_ticket = ticket }
    _ = try expected(capture, "profile_capture")
    for action in ["prepare_credentials_write", "credentials_committed", "begin_refresh", "vault_committed", "invalidate"] {
        try await rejectAction(f.bridge, action)
    }
    let stillBound = try await call(f.bridge, "send_code") { $0.email = "another@example.invalid"; $0.mode = "sign_in"; $0.now_ms = 6 }
    try check(stillBound.reply.failure?.code == "adoption_required" && stillBound.effect == nil, "adoption fence reopened login")
    try check(!String(describing: resolved.reply).contains("synthetic") && !String(describing: acceptedWrite).contains("synthetic"), "secret diagnostics")
    try await f.bridge.close()
}

private func safeRestartAndOldOwner() async throws {
    let f = try await Fixture(2); try await f.readyCode()
    let oldMarker = try await f.verify()
    let verifyRequest = try expected(await f.persist(oldMarker), "request")
    let accepted = try await receive(f.bridge, verifyRequest, tokenReply, now: 4)
    let write = try f.write(accepted); let receipt = try f.vault.commit(write)
    // Simulated process loss after secure bytes, before ACK/HTTP effect receipt.
    try await f.bridge.close()
    let restartedVault = NexusPendingAuthVault(backing: f.backing, exclusion: f.mutex)
    guard case let .record(record) = try restartedVault.load(f.scope) else { throw Failure.failed("safe checkpoint missing") }
    try check(record.bytes == receipt.record.bytes, "restart changed opaque accepted tokens")
    let opening = try await NexusServerAuth.restoreDurableFlow(flowID: f.scope.flowID, expectedRevision: record.revision,
        generation: generation + 1, vaultBytes: record.bytes, bootID: boot, nowMS: 5)
    guard let next = opening.bridge else { throw Failure.failed("safe restore failed") }
    let claim = try f.write(observe(opening.reply), generation: generation + 1)
    try check(claim.writer.owner != write.writer.owner && claim.expectedRevision == write.revision, "restored writer reused owner/revision")
    let oldCallback = try await receive(next, verifyRequest, tokenReply, now: UInt64.max)
    try check(oldCallback.reply.failure?.code == "stale_response" && oldCallback.effect == nil, "old owner callback accepted")
    let restored = try await ack(next, claim, restartedVault.commit(claim))
    _ = try expected(restored, "restored")
    let retry = try await call(next, "retry_current_user") { $0.now_ms = 6 }
    let readWrite = try f.write(retry, generation: generation + 1)
    let read = try expected(await ack(next, readWrite, restartedVault.commit(readWrite)), "request")
    try check(read.path == "/users/me" && read.bearer == "pending-synthetic-access", "safe restore lost accepted credentials or clock")
    try await next.close()
    let wrong = try await NexusServerAuth.restoreDurableFlow(flowID: Data(repeating: 99, count: 16), expectedRevision: record.revision,
        generation: generation + 1, vaultBytes: record.bytes, bootID: boot, nowMS: 6)
    try check(wrong.bridge == nil && wrong.reply.failure?.code == "pending_binding_mismatch", "foreign flow restored record")
}

private func markerRestartNeverReplays() async throws {
    let f = try await Fixture(3); try await f.readyCode()
    let marker = try f.write(await f.verify()); let receipt = try f.vault.commit(marker)
    try await f.bridge.close()
    let opening = try await NexusServerAuth.restoreDurableFlow(flowID: f.scope.flowID, expectedRevision: receipt.record.revision,
        generation: generation + 1, vaultBytes: receipt.record.bytes, bootID: boot, nowMS: 4)
    guard let next = opening.bridge else { throw Failure.failed("marker restore missing recovery handle") }
    _ = try expected(observe(opening.reply), "recovery_only")
    try check(opening.reply.state?.recovery_reason == "unknown_verification", "marker became reusable OTP")
    let replay = try await call(next, "verify_code") { $0.code = "001234"; $0.now_ms = 5 }
    try check(replay.reply.failure?.code == "recovery_only" && replay.effect == nil, "unknown OTP replay admitted")
    let read = try await call(next, "pending_write")
    try check(read.effect == nil && f.backing.stores == 3, "marker restore silently rewrote or claimed marker")
    try await next.close()
}

private func competingCASAndWrongReceipt() async throws {
    let f = try await Fixture(4)
    let opening = try await NexusServerAuth.openDurableFlow(flowID: f.scope.flowID, generation: generation, bootID: boot, nowMS: 0)
    guard let other = opening.bridge else { throw Failure.failed("second writer missing") }
    let first = try f.write(await f.send())
    let secondResponse = try await call(other, "send_code") { $0.email = "pending-abi@example.invalid"; $0.mode = "sign_in"; $0.now_ms = 1 }
    let second = try f.write(secondResponse)
    try check(first.writer.owner != second.writer.owner && first.writeID != second.writeID, "independent owners collided")
    let winner = try f.vault.commit(first)
    do { _ = try NexusPendingAuthVault(backing: f.backing, exclusion: f.mutex).commit(second); throw Failure.failed("CAS loser overwrote winner") }
    catch NexusPendingVaultError.revisionConflict { }
    let foreignAck = try await call(other, "pending_readback_committed") {
        $0.writer = Writer(second.writer); $0.write_id = second.writeID; $0.committed_bytes = Array(winner.record.bytes)
    }
    try check(foreignAck.reply.failure != nil && foreignAck.effect == nil, "same revision foreign record authorized HTTP")
    _ = try expected(await ack(f.bridge, first, winner), "request")
    try check(f.backing.stores == 1, "CAS loser changed store")
    try await f.bridge.close(); try await other.close()
}

private func unknownWriteAndCancellationSettlement() async throws {
    let f = try await Fixture(5); let write = try f.write(await f.send())
    f.backing.loseNextReadback()
    do { _ = try f.vault.commit(write); throw Failure.failed("lost readback reported committed") }
    catch NexusPendingVaultError.writeOutcomeUnknown { }
    _ = try await call(f.bridge, "pending_write_failed") { $0.writer = Writer(write.writer); $0.write_id = write.writeID; $0.outcome = "outcome_unknown" }
    let pending = try await call(f.bridge, "pending_write")
    try check(pending.reply.state?.pending_write_failure == "outcome_unknown" && f.write(pending).bytes == write.bytes, "unknown outcome lost exact pending record")
    let cancel = try await call(f.bridge, "request_cancel") { $0.now_ms = 2 }
    _ = try expected(cancel, "settlement_required")
    let intent = UUID()
    do { _ = try f.vault.beginCancellation(f.scope, intentID: intent, settlingWrite: write); throw Failure.failed("unknown latch allowed another operation") }
    catch NexusPendingVaultError.writeOutcomeUnknown { }
    _ = try f.vault.reconcile(f.scope)
    // Deliberately NO core ACK until cancellation intent is durable.
    _ = try f.vault.beginCancellation(f.scope, intentID: intent, settlingWrite: write)
    let settling = try f.vault.commit(write)
    try check(settling.cancellationIntent?.id == intent, "settlement receipt bypassed journal")
    let tombstoneReply = try await ack(f.bridge, write, settling)
    let tombstone = try f.write(tombstoneReply)
    try check(tombstone.terminalCancelled && tombstone.expectedRevision == write.revision && tombstoneReply.effect?.kind == "persist_pending",
              "cancel settlement released held HTTP")
    let terminalReceipt = try f.vault.commit(tombstone)
    _ = try expected(await ack(f.bridge, tombstone, terminalReceipt), "cancelled")
    try f.vault.finishCancellation(f.scope, intentID: intent, cancelledWriteID: tombstone.writeID)
    try await f.bridge.close()
    let restored = try await NexusServerAuth.restoreDurableFlow(flowID: f.scope.flowID, expectedRevision: tombstone.revision,
        generation: generation + 1, vaultBytes: terminalReceipt.record.bytes, bootID: boot, nowMS: 3)
    _ = try expected(observe(restored.reply), "cancelled")
    try await restored.bridge?.close()
}

private func emptyCancellationAndContextFence() async throws {
    let f = try await Fixture(6)
    let reply = try await call(f.bridge, "request_cancel") { $0.now_ms = 1 }
    let tombstone = try f.write(reply); let intent = UUID()
    try check(tombstone.terminalCancelled && tombstone.expectedRevision == 0, "empty cancel invented a safe state")
    let receipt = try f.vault.beginEmptyCancellation(intentID: intent, cancelledWrite: tombstone)
    let repeated = try f.vault.beginEmptyCancellation(intentID: intent, cancelledWrite: tombstone)
    try check(f.backing.stores == 1 && receipt.record.bytes == repeated.record.bytes, "initial cancellation retry changed store")
    guard case let .cancellationRecovery(recovered, record, candidate) = try f.vault.load(f.scope) else { throw Failure.failed("empty cancel intent lost on restart") }
    try check(recovered.id == intent && record?.terminalCancelled == true && candidate == nil, "empty cancel recovery wrong")
    _ = try expected(await ack(f.bridge, tombstone, receipt), "cancelled")
    try f.vault.finishCancellation(f.scope, intentID: intent, cancelledWriteID: tombstone.writeID)
    try await f.bridge.close()
    let legacy = try await NexusServerAuth.openFlow(generation: generation)
    guard let bridge = legacy.bridge else { throw Failure.failed("legacy opening regression") }
    for action in ["pending_write", "pending_readback_committed", "request_cancel"] { try await rejectAction(bridge, action) }
    try await bridge.close()
}

/// Every URL is intercepted; this never falls through to a network loader.
private final class UnknownHTTP: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }
    override func stopLoading() { }
}
private func durableUnknownHTTPCallback() async throws {
    let f = try await Fixture(7); try await f.readyCode()
    let verification = try await f.persist(f.verify())
    _ = try expected(verification, "request")
    let request = try NexusAuthHTTPRequest(replyJSON: verification.reply.raw, ownerContext: f.bridge.ownerContext)
    let http = try NexusAuthHTTPExecutor(client: NexusAuthHTTPClient(build: 1, version: "0.0.0-pending-fixture"), testingProtocols: [UnknownHTTP.self])
    let result = await http.execute(request) { NexusAuthHTTPTime(monotonicMS: 4, unixMS: 1_793_892_374_000) }
    try check(result.ownerContext == .durableFlow && result.unknownReason == .network, "durable HTTP owner changed")
    let unknown = try observe(await f.bridge.call(action: result.rustAction()))
    _ = try expected(unknown, "persist_pending")
    let failed = try await f.persist(unknown)
    _ = try expected(failed, "failure")
    try check(failed.reply.state?.stage == "recovery_only", "unknown HTTP allowed OTP reuse")
    let retry = try await call(f.bridge, "verify_code") { $0.code = "001234"; $0.now_ms = 5 }
    try check(retry.reply.failure?.code == "recovery_only" && retry.effect == nil, "unknown HTTP replayed OTP")
    try await f.bridge.close()
}

@main private struct PendingAuthProbe {
    static func main() async {
        do {
            try await normalLoginAndAdoptionFence()
            try await safeRestartAndOldOwner()
            try await markerRestartNeverReplays()
            try await competingCASAndWrongReceipt()
            try await unknownWriteAndCancellationSettlement()
            try await emptyCancellationAndContextFence()
            try await durableUnknownHTTPCallback()
            print("PASS: actual Swift→C→Rust durable-flow/vault probe; exact write-ahead, leading-zero OTP, restart, CAS, unknown, cancellation and adoption fence; synthetic backing only")
        } catch {
            if case let Failure.failed(label) = error { print("FAIL: " + label) }
            else { print("FAIL: durable-flow probe rejected an expected operation (details redacted)") }
            Foundation.exit(1)
        }
    }
}
