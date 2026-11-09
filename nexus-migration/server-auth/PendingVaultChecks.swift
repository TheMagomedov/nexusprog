import Foundation

private enum Failure: Error { case failed(String), injected }
private func check(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try value() else { throw Failure.failed(message) }
}
private func expect(_ expected: NexusPendingVaultError, _ body: () throws -> Void) throws {
    do { try body(); throw Failure.failed("Expected safe error") }
    catch let actual as NexusPendingVaultError { try check(actual == expected, "Unexpected safe error") }
}
private final class Mutex: NexusVaultExclusion, @unchecked Sendable {
    let lock = NSLock()
    func withExclusive<T>(_ body: () throws -> T) throws -> T { lock.lock(); defer { lock.unlock() }; return try body() }
}
private struct DeniedExclusion: NexusVaultExclusion {
    func withExclusive<T>(_ body: () throws -> T) throws -> T { throw NexusVaultError.lockBusy }
}
private final class Backing: NexusVaultBacking, @unchecked Sendable {
    enum Fault { case none, beforeStore, afterStore, afterStoreUnreadable, successUnreadable, corruptReadback }
    let lock = NSLock()
    var records: [String: Data] = [:]
    var next = Fault.none
    var unreadable = 0
    private(set) var stores = 0
    func inject(_ value: Fault) { lock.lock(); defer { lock.unlock() }; next = value }
    func failRead() { lock.lock(); defer { lock.unlock() }; unreadable += 1 }
    func raw() -> [String: Data] { lock.lock(); defer { lock.unlock() }; return records }
    func replace(_ bytes: Data) { lock.lock(); defer { lock.unlock() }; for key in records.keys { records[key] = bytes } }
    func read(key: String) throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        if unreadable > 0 { unreadable -= 1; throw Failure.injected }
        return records[key]
    }
    func store(key: String, bytes: Data, replacing: Bool) throws {
        lock.lock(); defer { lock.unlock() }; stores += 1
        guard replacing == (records[key] != nil) else { throw Failure.injected }
        let fault = next; next = .none
        if fault == .beforeStore { throw Failure.injected }
        records[key] = bytes
        if fault == .afterStoreUnreadable || fault == .successUnreadable { unreadable += 1 }
        if fault == .corruptReadback { records[key] = Data("{}".utf8) }
        if fault == .afterStore || fault == .afterStoreUnreadable { throw Failure.injected }
    }
}
private struct Fixture {
    let backing = Backing()
    let lock = Mutex()
    var vault: NexusPendingAuthVault { NexusPendingAuthVault(backing: backing, exclusion: lock) }
    let scope = try! NexusPendingVaultScope(flowID: Data(repeating: 1, count: 16))
    func write(_ id: Character = "a", expected: UInt64 = 0, owner: UInt8 = 2, generation: UInt64 = 7,
               sequence: UInt64? = nil, terminal: Bool = false, payload: Data? = nil,
               scope: NexusPendingVaultScope? = nil) throws -> NexusPendingVaultWrite {
        try NexusPendingVaultWrite(scope: scope ?? self.scope, expectedRevision: expected, revision: expected + 1,
            writer: NexusPendingWriter(owner: Data(repeating: owner, count: 32), generation: generation, writeSequence: sequence ?? expected + 1),
            writeID: String(repeating: String(id), count: 64), terminalCancelled: terminal,
            bytes: payload ?? Data("synthetic-secret-\(id)".utf8))
    }
}

private func basicCASAndNamespace() throws {
    let f = Fixture(); let vault = f.vault
    guard case .missing = try vault.load(f.scope) else { throw Failure.failed("Missing differs") }
    let first = try f.write(); let receipt = try vault.commit(first)
    try check(receipt.record.bytes == first.bytes && receipt.record.writer == first.writer, "Exact bytes/writer readback")
    _ = try vault.commit(first); try check(f.backing.stores == 1, "Exact retry writes nothing")
    try expect(.revisionConflict) { _ = try vault.commit(f.write("b")) }
    try expect(.revisionConflict) { _ = try vault.commit(f.write(payload: Data("changed-secret".utf8))) }
    let other = try NexusPendingVaultScope(flowID: Data(repeating: 3, count: 16))
    _ = try vault.commit(f.write("b", scope: other))
    try check(f.backing.raw().count == 2 && f.backing.raw().keys.allSatisfy { $0.hasPrefix("pending-auth-v1:") }, "Flow namespace distinct")
    let diagnostic = "\(first) \(receipt) \(try vault.load(f.scope))"
    try check(!diagnostic.contains("synthetic-secret"), "Redacted descriptions")
}
private func writerFencingAndWideIntegers() throws {
    let f = Fixture(); let vault = f.vault
    _ = try vault.commit(f.write())
    try expect(.staleWriter) { _ = try vault.commit(f.write("b", expected: 1, owner: 3)) }
    try expect(.staleWriter) { _ = try vault.commit(f.write("b", expected: 1, generation: 6)) }
    try expect(.staleWriter) { _ = try vault.commit(f.write("b", expected: 1, sequence: 1)) }
    let next = try f.write("b", expected: 1, owner: 3, generation: UInt64.max - 1, sequence: UInt64.max)
    _ = try vault.commit(next)
    guard case .record(let restored) = try f.vault.load(f.scope) else { throw Failure.failed("Wide state missing") }
    try check(restored.writer.generation == UInt64.max - 1 && restored.writer.writeSequence == UInt64.max, "UInt64 exactness")
    _ = try vault.commit(f.write("c", expected: 2, owner: 4, generation: UInt64.max, sequence: 1))
    try expect(.staleWriter) { _ = try vault.commit(f.write("d", expected: 3, owner: 5, generation: UInt64.max)) }
}
private func definiteAndUnknownOutcomes() throws {
    let f = Fixture(); let vault = f.vault; let first = try f.write()
    f.backing.failRead()
    try expect(.unavailableBeforeWrite) { _ = try vault.commit(first) }
    try check(f.backing.stores == 0, "Read failure is definitely before write")
    let denied = NexusPendingAuthVault(backing: f.backing, exclusion: DeniedExclusion())
    try expect(.exclusionUnavailableBeforeWrite) { _ = try denied.commit(first) }
    try check(f.backing.stores == 0, "Lock failure is definitely before write")
    f.backing.inject(.beforeStore)
    try expect(.writeOutcomeUnknown) { _ = try vault.commit(first) }
    try expect(.writeOutcomeUnknown) { _ = try vault.load(f.scope) }
    try expect(.writeOutcomeUnknown) { _ = try vault.reconcile(f.scope) }
    try expect(.writeOutcomeUnknown) { _ = try vault.commit(f.write("b")) }
    let attempts = f.backing.stores
    _ = try vault.commit(first)
    try check(f.backing.stores == attempts + 1, "Only exact write retry may resolve old-state readback")
    f.backing.inject(.afterStore)
    let second = try f.write("b", expected: 1)
    try check(try vault.commit(second).record.bytes == second.bytes, "Exact readback resolves lost reply")
    for fault in [Backing.Fault.afterStoreUnreadable, .successUnreadable] {
        let g = Fixture(); let instance = g.vault; let write = try g.write(); g.backing.inject(fault)
        try expect(.writeOutcomeUnknown) { _ = try instance.commit(write) }
        let attempts = g.backing.stores
        try expect(.writeOutcomeUnknown) { _ = try instance.commit(g.write("b", expected: 1)) }
        guard case .record(let actual) = try instance.reconcile(g.scope) else { throw Failure.failed("Exact reconciliation missing") }
        try check(actual.bytes == write.bytes && g.backing.stores == attempts, "Reconcile actual readback without rewrite")
        _ = try instance.commit(write); try check(g.backing.stores == attempts, "Repeated actual receipt is read-only")
    }
    let g = Fixture(); let instance = g.vault; g.backing.inject(.corruptReadback)
    try expect(.writeOutcomeUnknown) { _ = try instance.commit(g.write()) }
    try expect(.writeOutcomeUnknown) { _ = try instance.commit(g.write("b")) }
    try expect(.writeOutcomeUnknown) { _ = try instance.reconcile(g.scope) }
    try expect(.corrupt) { _ = try g.vault.load(g.scope) }
}
private final class Results: @unchecked Sendable {
    let lock = NSLock(); var successes = 0; var conflicts = 0
    func add(_ success: Bool) { lock.lock(); defer { lock.unlock() }; if success { successes += 1 } else { conflicts += 1 } }
}
private func concurrentCAS() throws {
    let f = Fixture(); let results = Results(); let group = DispatchGroup()
    for owner: UInt8 in [2, 3] {
        let vault = f.vault; let write = try f.write(owner == 2 ? "a" : "b", owner: owner)
        group.enter(); DispatchQueue.global().async {
            defer { group.leave() }
            do { _ = try vault.commit(write); results.add(true) }
            catch { results.add(false) }
        }
    }
    guard group.wait(timeout: .now() + 3) == .success else { throw Failure.failed("Concurrent test timeout") }
    try check(results.successes == 1 && results.conflicts == 1 && f.backing.stores == 1, "One CAS winner")
}
private func cancellationAndRecovery() throws {
    let f = Fixture(); let vault = f.vault; let pending = try f.write(); let intentID = UUID()
    try expect(.settlementRequired) { _ = try vault.beginCancellation(f.scope, intentID: intentID) }
    _ = try vault.beginCancellation(f.scope, intentID: intentID, settlingWrite: pending)
    guard case .cancellationRecovery(let intent, let old, let recovered) = try f.vault.load(f.scope), let recovered else { throw Failure.failed("Durable candidate missing") }
    try check(old == nil && intent.id == intentID && recovered.bytes == pending.bytes, "Initial candidate retained")
    try expect(.revisionConflict) { _ = try vault.beginCancellation(f.scope, intentID: UUID(), settlingWrite: pending) }
    try expect(.cancellationPending) { _ = try vault.commit(f.write("b")) }
    try expect(.settlementRequired) { _ = try vault.commit(f.write("b", terminal: true)) }
    try expect(.settlementRequired) { try vault.finishCancellation(f.scope, intentID: intentID, cancelledWriteID: pending.writeID) }
    let receipt = try vault.commit(recovered)
    try check(receipt.cancellationIntent?.id == intentID, "Settling receipt retains cancel fence")
    let tombstone = try f.write("b", expected: 1, terminal: true)
    _ = try vault.commit(tombstone)
    guard case .cancellationRecovery(_, let terminal, _) = try f.vault.load(f.scope) else { throw Failure.failed("Journal cleared before Rust ACK") }
    try check(terminal?.terminalCancelled == true, "Rust tombstone awaits terminal ACK")
    try expect(.revisionConflict) { try vault.finishCancellation(f.scope, intentID: UUID(), cancelledWriteID: tombstone.writeID) }
    try vault.finishCancellation(f.scope, intentID: intentID, cancelledWriteID: tombstone.writeID)
    try vault.finishCancellation(f.scope, intentID: intentID, cancelledWriteID: tombstone.writeID)
    try expect(.revisionConflict) { try vault.finishCancellation(f.scope, intentID: UUID(), cancelledWriteID: tombstone.writeID) }
    guard case .record(let actual) = try f.vault.load(f.scope) else { throw Failure.failed("Terminal tombstone missing") }
    try check(actual.terminalCancelled && actual.bytes == tombstone.bytes, "Terminal state retained, no purge")
    try expect(.terminalFlow) { _ = try vault.commit(f.write("c", expected: 2)) }
}
private func cancellationLostRepliesAndUnknownFence() throws {
    let f = Fixture(); let vault = f.vault; let pending = try f.write(); let intentID = UUID()
    f.backing.inject(.afterStoreUnreadable)
    try expect(.writeOutcomeUnknown) { _ = try vault.commit(pending) }
    try expect(.writeOutcomeUnknown) { _ = try vault.beginCancellation(f.scope, intentID: intentID, settlingWrite: pending) }
    _ = try vault.commit(pending) // Exact reconciliation, no Rust ACK or HTTP.
    f.backing.inject(.afterStoreUnreadable)
    try expect(.writeOutcomeUnknown) { _ = try vault.beginCancellation(f.scope, intentID: intentID, settlingWrite: pending) }
    try expect(.writeOutcomeUnknown) { _ = try vault.commit(pending) }
    _ = try vault.beginCancellation(f.scope, intentID: intentID, settlingWrite: pending)
    try check(try vault.commit(pending).cancellationIntent?.id == intentID, "Old readback cannot bypass journal")
    let terminal = try f.write("b", expected: 1, terminal: true)
    _ = try vault.commit(terminal)
    f.backing.inject(.successUnreadable)
    try expect(.writeOutcomeUnknown) { try vault.finishCancellation(f.scope, intentID: intentID, cancelledWriteID: terminal.writeID) }
    try expect(.writeOutcomeUnknown) { _ = try vault.load(f.scope) }
    try vault.finishCancellation(f.scope, intentID: intentID, cancelledWriteID: terminal.writeID)
    guard case .record(let record) = try vault.load(f.scope) else { throw Failure.failed("Finish retry missing") }
    try check(record.terminalCancelled, "Unknown finish resolves exact terminal metadata")
    let g = Fixture(); let known = g.vault; _ = try known.commit(g.write())
    let nextIntent = UUID(); _ = try known.beginCancellation(g.scope, intentID: nextIntent)
    let cancelled = try g.write("b", expected: 1, terminal: true)
    _ = try known.commit(cancelled)
    try known.finishCancellation(g.scope, intentID: nextIntent, cancelledWriteID: cancelled.writeID)
    guard case .record(let settled) = try g.vault.load(g.scope) else { throw Failure.failed("No-pending cancellation missing") }
    try check(settled.terminalCancelled, "Cancellation of durable current record")
}
private func emptyCancellationBootstrap() throws {
    let f = Fixture(); let vault = f.vault; let intentID = UUID(); let terminal = try f.write("c", terminal: true)
    try expect(.invalidInput) { _ = try vault.beginEmptyCancellation(intentID: intentID, cancelledWrite: f.write()) }
    try expect(.invalidInput) { _ = try vault.beginEmptyCancellation(intentID: intentID, cancelledWrite: f.write("c", expected: 1, terminal: true)) }
    try check(f.backing.stores == 0, "Invalid bootstrap never writes")
    f.backing.failRead()
    try expect(.unavailableBeforeWrite) { _ = try vault.beginEmptyCancellation(intentID: intentID, cancelledWrite: terminal) }
    try check(f.backing.stores == 0, "Unavailable is not empty")
    let receipt = try vault.beginEmptyCancellation(intentID: intentID, cancelledWrite: terminal)
    try check(receipt.record.bytes == terminal.bytes && receipt.cancellationIntent?.id == intentID, "Atomic initial tombstone and journal")
    guard case .cancellationRecovery(let intent, let record, let pending) = try f.vault.load(f.scope) else { throw Failure.failed("Empty cancel restart loses journal") }
    try check(intent.id == intentID && record?.terminalCancelled == true && pending == nil, "Restart observes terminal candidate plus intent")
    _ = try vault.beginEmptyCancellation(intentID: intentID, cancelledWrite: terminal)
    try check(f.backing.stores == 1, "Exact initial cancellation retry no write")
    try expect(.revisionConflict) { _ = try vault.beginEmptyCancellation(intentID: UUID(), cancelledWrite: terminal) }
    try expect(.revisionConflict) { _ = try vault.beginEmptyCancellation(intentID: intentID, cancelledWrite: f.write("d", terminal: true)) }
    try vault.finishCancellation(f.scope, intentID: intentID, cancelledWriteID: terminal.writeID) // only after core ACK in real driver
    let count = f.backing.stores
    let repeated = try vault.beginEmptyCancellation(intentID: intentID, cancelledWrite: terminal)
    try check(repeated.cancellationIntent == nil && f.backing.stores == count, "Exact completed bootstrap remains terminal")
    try expect(.revisionConflict) { _ = try vault.beginEmptyCancellation(intentID: UUID(), cancelledWrite: terminal) }

    for fault in [Backing.Fault.beforeStore, .afterStoreUnreadable, .successUnreadable] {
        let g = Fixture(); let instance = g.vault; let tombstone = try g.write("c", terminal: true); let id = UUID()
        g.backing.inject(fault)
        try expect(.writeOutcomeUnknown) { _ = try instance.beginEmptyCancellation(intentID: id, cancelledWrite: tombstone) }
        try expect(.writeOutcomeUnknown) { _ = try instance.load(g.scope) }
        try expect(.writeOutcomeUnknown) { _ = try instance.commit(g.write()) }
        try expect(.writeOutcomeUnknown) { _ = try instance.beginCancellation(g.scope, intentID: id) }
        try expect(.writeOutcomeUnknown) { _ = try instance.beginEmptyCancellation(intentID: UUID(), cancelledWrite: tombstone) }
        _ = try instance.beginEmptyCancellation(intentID: id, cancelledWrite: tombstone)
        guard case .cancellationRecovery(_, let committed, _) = try g.vault.load(g.scope) else { throw Failure.failed("Initial retry lost intent") }
        try check(committed?.bytes == tombstone.bytes, "Initial retry preserves exact tombstone")
    }
    let foreign = Fixture(); _ = try foreign.vault.commit(foreign.write())
    try expect(.revisionConflict) { _ = try foreign.vault.beginEmptyCancellation(intentID: UUID(), cancelledWrite: foreign.write("c", terminal: true)) }
    try check(foreign.backing.stores == 1, "Initial cancel never overwrites current credentials")
    foreign.backing.replace(Data("{}".utf8))
    try expect(.corrupt) { _ = try foreign.vault.beginEmptyCancellation(intentID: UUID(), cancelledWrite: foreign.write("c", terminal: true)) }
    try check(foreign.backing.stores == 1, "Corrupt is not empty")
}

private func corruptionAndWholeEnvelopeBounds() throws {
    for bytes in [Data(), Data("{}".utf8), Data([0xff]), Data(repeating: 0, count: 384 * 1024 + 1)] {
        let f = Fixture(); _ = try f.vault.commit(f.write()); f.backing.replace(bytes)
        try expect(.corrupt) { _ = try f.vault.load(f.scope) }
        try expect(.corrupt) { _ = try f.vault.commit(f.write("b", expected: 1)) }
    }
    for field in ["server", "contract", "namespace", "payloadSHA256"] {
        let f = Fixture(); _ = try f.vault.commit(f.write())
        let original = String(decoding: f.backing.raw().values.first!, as: UTF8.self)
        let changed = original.replacingOccurrences(of: "\"\(field)\":\"", with: "\"\(field)\":\"x")
        f.backing.replace(Data(changed.utf8))
        try expect(.corrupt) { _ = try f.vault.load(f.scope) }
    }
    let copied = Fixture(); _ = try copied.vault.commit(copied.write())
    let originalBytes = copied.backing.raw().values.first!
    let another = try NexusPendingVaultScope(flowID: Data(repeating: 9, count: 16))
    _ = try copied.vault.commit(copied.write("b", scope: another))
    copied.backing.replace(originalBytes)
    try expect(.corrupt) { _ = try copied.vault.load(another) }
    let g = Fixture(); _ = try g.vault.commit(g.write())
    let raw = String(decoding: g.backing.raw().values.first!, as: UTF8.self)
    g.backing.replace(Data(("{\"version\":1," + raw.dropFirst()).utf8))
    try expect(.corrupt) { _ = try g.vault.load(g.scope) }
    let f = Fixture(); let vault = f.vault; let payload = Data(repeating: 65, count: 128 * 1024)
    _ = try vault.commit(f.write(payload: payload))
    _ = try vault.beginCancellation(f.scope, intentID: UUID(), settlingWrite: f.write("b", expected: 1, payload: payload))
    let size = f.backing.raw().values.first!.count
    try check(size > 256 * 1024 && size <= 384 * 1024, "Whole envelope includes two base64 payloads")
    try expect(.invalidInput) { _ = try f.write(payload: Data(repeating: 0, count: 128 * 1024 + 1)) }
    try expect(.invalidInput) { _ = try NexusPendingVaultScope(flowID: Data(repeating: 0, count: 16)) }
    try expect(.invalidInput) { _ = try NexusPendingWriter(owner: Data(repeating: 0, count: 32), generation: 0, writeSequence: 1) }
}
private func productionLockReuse() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-pending-lock-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let first = try NexusVaultFileExclusion(sharedContainer: folder)
    let second = try NexusVaultFileExclusion(sharedContainer: folder)
    let f = Fixture(); let a = NexusPendingAuthVault(backing: f.backing, exclusion: first)
    let b = NexusPendingAuthVault(backing: f.backing, exclusion: second)
    try first.withExclusive {
        try expect(.exclusionUnavailableBeforeWrite) { _ = try b.commit(f.write()) }
    }
    _ = try a.commit(f.write()); _ = try b.commit(f.write())
    try check(f.backing.stores == 1, "Production shared file lock reusable after release")
}
@main private enum PendingVaultChecks {
    static func main() throws {
        try basicCASAndNamespace()
        try writerFencingAndWideIntegers()
        try definiteAndUnknownOutcomes()
        try concurrentCAS()
        try cancellationAndRecovery()
        try cancellationLostRepliesAndUnknownFence()
        try emptyCancellationBootstrap()
        try corruptionAndWholeEnvelopeBounds()
        try productionLockReuse()
        print("PASS: 9 pending-vault synthetic suites; fresh-temp production lock reuse; no Keychain, HTTP, app or user stores")
    }
}
