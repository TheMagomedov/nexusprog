import Foundation

// Synthetic executor checks only. This executable never instantiates a Keychain
// backing or file exclusion and never reads/writes real credentials or app data.
private enum CheckFailure: Error { case failed(String), injected }
private func check(_ condition: @autoclosure () -> Bool, _ name: String) throws {
    guard condition() else { throw CheckFailure.failed(name) }
}
private func expect(_ error: NexusVaultError, _ name: String, _ action: () throws -> Void) throws {
    do { try action(); throw CheckFailure.failed(name) }
    catch let actual as NexusVaultError { try check(actual == error, name) }
}

private final class TestExclusion: NexusVaultExclusion, @unchecked Sendable {
    private let lock = NSLock()
    func withExclusive<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }; return try body()
    }
}

private final class TestBacking: NexusVaultBacking, @unchecked Sendable {
    enum Fault { case none, beforeWrite, afterWrite, afterWriteUnreadable, successUnreadable }
    private let lock = NSLock()
    private var records: [String: Data] = [:]
    private var fault: Fault = .none
    private var readsToFail = 0
    private(set) var stores = 0 // Tests read this only after synchronous/concurrent work joins.
    func inject(_ next: Fault) { lock.lock(); defer { lock.unlock() }; fault = next }
    func failRead() { lock.lock(); defer { lock.unlock() }; readsToFail += 1 }
    func corrupt(_ bytes: Data) {
        lock.lock(); defer { lock.unlock() }
        for key in records.keys { records[key] = bytes }
    }
    func raw() -> Data { lock.lock(); defer { lock.unlock() }; return records.values.first! }
    func read(key: String) throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        if readsToFail > 0 { readsToFail -= 1; throw NexusVaultError.keychainFailure(-25308) }
        return records[key]
    }
    func store(key: String, bytes: Data, replacing: Bool) throws {
        lock.lock(); defer { lock.unlock() }
        stores += 1
        let currentFault = fault; fault = .none
        if case .beforeWrite = currentFault { throw CheckFailure.injected }
        guard replacing == (records[key] != nil) else { throw CheckFailure.injected }
        records[key] = bytes
        if case .afterWriteUnreadable = currentFault { readsToFail += 1; throw CheckFailure.injected }
        if case .successUnreadable = currentFault { readsToFail += 1 }
        if case .afterWrite = currentFault { throw CheckFailure.injected }
    }
}

private struct Fixture {
    let scope = try! NexusVaultScope(accountID: "7ffb69b0-5f36-4a13-b71f-3ab1247890ef")
    let backing = TestBacking()
    let exclusion = TestExclusion()
    var vault: NexusAuthVault { NexusAuthVault(backing: backing, exclusion: exclusion) }
    func write(_ char: Character, expected: UInt64, state: NexusVaultCredentialState = .ready) throws -> NexusVaultWrite {
        try NexusVaultWrite(scope: scope, expectedRevision: expected, revision: expected+1, state: state,
            writeID: String(repeating: String(char), count: 64), bytes: Data("opaque-secret-fixture-\(char)-\(expected)".utf8))
    }
}

private func basicIsolationAndIdempotency() throws {
    let f=Fixture(); let vault=f.vault; let w=try f.write("a",expected:0)
    try expect(.invalidInput,"empty account cannot create unrecoverable signout journal") {
        _ = try vault.beginSignOut(f.scope,intentID:UUID())
    }
    if case .empty = try vault.load(f.scope) {} else { throw CheckFailure.failed("initial empty") }
    let first=try vault.commit(w); let repeatReceipt=try f.vault.commit(w)
    try check(first.record.bytes == w.bytes && repeatReceipt.record.bytes == w.bytes,"exact opaque bytes")
    try check(f.backing.stores == 1,"idempotent retry does not write twice")
    let other=try NexusVaultScope(accountID:"ae08ab27-f4be-4c98-8cc8-37be6238dbaa")
    if case .empty = try vault.load(other) {} else { throw CheckFailure.failed("account isolation") }
    let wrong=try f.write("b",expected:0)
    try expect(.conflict,"same revision different identity"){_ = try vault.commit(wrong)}
    let substituted=try NexusVaultWrite(scope:f.scope,expectedRevision:0,revision:1,state:.ready,writeID:w.writeID,bytes:Data("different-secret".utf8))
    try expect(.conflict,"same identity different bytes"){_ = try vault.commit(substituted)}
    try check(!String(reflecting:first).contains("opaque-secret"),"receipt diagnostics redacted")
    try check(!String(reflecting:w).contains("opaque-secret"),"write diagnostics redacted")
}

private func failuresBeforeAndAfterAtomicWrite() throws {
    let f=Fixture();let w=try f.write("a",expected:0)
    f.backing.inject(.beforeWrite)
    try expect(.writeOutcomeUnknown,"prewrite failure never receipt"){_ = try f.vault.commit(w)}
    if case .empty = try f.vault.load(f.scope) {} else {throw CheckFailure.failed("before write untouched")}
    _ = try f.vault.commit(w)
    let next=try f.write("b",expected:1,state:.rotationPending)
    f.backing.inject(.afterWrite)
    let resolved=try f.vault.commit(next)
    try check(resolved.record.writeID==next.writeID,"lost write reply exact readback")
    let third=try f.write("c",expected:2)
    f.backing.inject(.afterWriteUnreadable)
    try expect(.writeOutcomeUnknown,"unreadable postwrite uncertain"){_ = try f.vault.commit(third)}
    let count=f.backing.stores
    let retry=try f.vault.commit(third)
    try check(retry.record.bytes==third.bytes && f.backing.stores==count,"restart exact retry after unknown write")
    let fourth=try f.write("d",expected:3)
    f.backing.inject(.successUnreadable)
    try expect(.writeOutcomeUnknown,"successful OS write but unreadable receipt remains unknown"){_ = try f.vault.commit(fourth)}
    let writesAfterSuccess=f.backing.stores
    _ = try f.vault.commit(fourth)
    try check(f.backing.stores==writesAfterSuccess,"readback failure exact retry avoids second write")
    f.backing.failRead()
    try expect(.keychainFailure(-25308),"locked storage not empty"){_ = try f.vault.load(f.scope)}
}

private final class Results: @unchecked Sendable {
    private let lock=NSLock(); private var values:[Bool]=[]
    func append(_ success:Bool){lock.lock();defer{lock.unlock()};values.append(success)}
    func successes()->Int{lock.lock();defer{lock.unlock()};return values.filter{$0}.count}
}
private func twoInstancesCannotBothWinCAS() throws {
    let f=Fixture();let a=f.vault;let b=f.vault
    let aw=try f.write("a",expected:0);let bw=try f.write("b",expected:0)
    let results=Results();let group=DispatchGroup()
    for (vault,write) in [(a,aw),(b,bw)] {
        group.enter();DispatchQueue.global().async {
            do {_ = try vault.commit(write);results.append(true)} catch {results.append(false)}
            group.leave()
        }
    }
    group.wait()
    try check(results.successes()==1 && f.backing.stores==1,"one winner across executor instances")
}

private func signOutSurvivesPendingWriteAndRestart() throws {
    let f=Fixture();let vault=f.vault
    _ = try vault.commit(f.write("a",expected:0))
    let pending=try f.write("b",expected:1,state:.rotationPending)
    let intentID=UUID()
    let intent=try vault.beginSignOut(f.scope,intentID:intentID,settlingWrite:pending)
    try check(intent.settlingWriteID==pending.writeID,"journal binds only pending write")
    if case .signOutRecovery(_,let record,_)=try f.vault.load(f.scope) {
        try check(record?.revision==1,"restart sees journal before pending CAS")
    } else {throw CheckFailure.failed("restart must not restore ordinary auth")}
    let foreign=try f.write("c",expected:1)
    try expect(.signOutPending,"journal blocks another ready write"){_ = try f.vault.commit(foreign)}
    let settled=try f.vault.commit(pending)
    try check(settled.signOutIntent?.id==intentID,"pending CAS preserves signout fence")
    if case .signOutRecovery(_,let record,_)=try f.vault.load(f.scope) {
        try check(record?.revision==2,"restart sees settled revision inside journal")
    } else {throw CheckFailure.failed("settlement cannot remove journal")}
    try expect(.conflict,"wrong journal identity"){_ = try vault.beginSignOut(f.scope,intentID:UUID(),settlingWrite:pending)}
    try expect(.conflict,"cannot finish before revoked"){try vault.finishSignOut(f.scope,intentID:intentID,revokedWriteID:pending.writeID)}
    let revoked=try f.write("d",expected:2,state:.revoked)
    _ = try f.vault.commit(revoked)
    // Even a committed tombstone keeps the journal until the Rust ack completes.
    if case .signOutRecovery(_,let record,_)=try f.vault.load(f.scope) {try check(record?.state == .revoked,"revoked waits for ack")}
    else {throw CheckFailure.failed("journal prematurely cleared")}
    try f.vault.finishSignOut(f.scope,intentID:intentID,revokedWriteID:revoked.writeID)
    try f.vault.finishSignOut(f.scope,intentID:intentID,revokedWriteID:revoked.writeID)
    if case .record(let record)=try f.vault.load(f.scope) {try check(record.state == .revoked,"terminal revoked restore")}
    else {throw CheckFailure.failed("terminal tombstone missing")}
}

private func signOutAfterReadyCASAndLostJournalReply() throws {
    let f=Fixture();let pending=try f.write("a",expected:0)
    _ = try f.vault.commit(pending) // OS CAS completed before its Rust ACK.
    let intentID=UUID();f.backing.inject(.afterWriteUnreadable)
    try expect(.writeOutcomeUnknown,"unknown journal commit requires reconciliation") {
        _ = try f.vault.beginSignOut(f.scope,intentID:intentID,settlingWrite:pending)
    }
    let writes=f.backing.stores
    _ = try f.vault.beginSignOut(f.scope,intentID:intentID,settlingWrite:pending)
    try check(f.backing.stores==writes,"journal retry exact identity")
    let receipt=try f.vault.commit(pending)
    try check(receipt.signOutIntent?.id==intentID,"old ready receipt reports signout recovery")
    if case .signOutRecovery(_,let record,_)=try f.vault.load(f.scope) {try check(record?.state == .ready,"ready hidden by journal")}
    else {throw CheckFailure.failed("ready revived before tombstone")}
    let next=try f.write("b",expected:1)
    try expect(.signOutPending,"no later ready credential before tombstone"){_ = try f.vault.commit(next)}
}

private func cancelLoginBeforeInitialCASCanRecoverWithoutLostFlowMemory() throws {
    let f=Fixture();let pending=try f.write("a",expected:0);let intentID=UUID()
    let otherScope=try NexusVaultScope(accountID:"ae08ab27-f4be-4c98-8cc8-37be6238dbaa")
    try expect(.invalidInput,"journal cannot settle another account") {
        _ = try f.vault.beginSignOut(otherScope,intentID:intentID,settlingWrite:pending)
    }
    _ = try f.vault.beginSignOut(f.scope,intentID:intentID,settlingWrite:pending)
    // Recreate the executor and recover solely from secure journal bytes.
    guard case .signOutRecovery(let restoredIntent,let current,let recovered)=try f.vault.load(f.scope),
          let recoveryWrite=recovered else {throw CheckFailure.failed("pending login recovery bytes missing")}
    try check(current==nil && restoredIntent.id==intentID,"pending login not published as existing credential")
    try check(recoveryWrite.bytes==pending.bytes && recoveryWrite.writeID==pending.writeID,"exact pending write survives restart")
    let receipt=try f.vault.commit(recoveryWrite)
    try check(receipt.signOutIntent?.id==intentID,"initial CAS remains behind signout fence")
    // A real driver now restores this Rust payload solely to create its revoked
    // successor; this synthetic fixture checks only the platform transaction.
    let revoked=try f.write("b",expected:1,state:.revoked)
    _ = try f.vault.commit(revoked)
    try f.vault.finishSignOut(f.scope,intentID:intentID,revokedWriteID:revoked.writeID)
    guard case .record(let terminal)=try f.vault.load(f.scope) else {throw CheckFailure.failed("recovery did not finish")}
    try check(terminal.state == .revoked,"cancelled login never reopens account")
}

private func corruptedRecordsNeverBecomeEmpty() throws {
    for corruption in [Data(),Data("{}".utf8),Data([0xff]),Data(repeating:0,count:256*1024+1)] {
        let f=Fixture();_ = try f.vault.commit(f.write("a",expected:0));f.backing.corrupt(corruption)
        try expect(.malformedRecord,"corrupted secure envelope"){_ = try f.vault.load(f.scope)}
        try expect(.malformedRecord,"corruption does not permit insert"){_ = try f.vault.commit(f.write("b",expected:0))}
    }
    for field in ["accountID","server","payloadSHA256"] {
        let f=Fixture();_ = try f.vault.commit(f.write("a",expected:0))
        var raw=String(decoding:f.backing.raw(),as:UTF8.self)
        if field=="accountID" {raw=raw.replacingOccurrences(of:f.scope.accountID,with:"ae08ab27-f4be-4c98-8cc8-37be6238dbaa")}
        else if field=="server" {raw=raw.replacingOccurrences(of:"nexus-corp",with:"other-host")}
        else {raw=raw.replacingOccurrences(of:"\"payloadSHA256\":\"",with:"\"payloadSHA256\":\"x")}
        f.backing.corrupt(Data(raw.utf8))
        try expect(.malformedRecord,"bound envelope corruption"){_ = try f.vault.load(f.scope)}
    }
    let f=Fixture();_ = try f.vault.commit(f.write("a",expected:0))
    let raw=String(decoding:f.backing.raw(),as:UTF8.self)
    f.backing.corrupt(Data(("{\"version\":1,"+raw.dropFirst()).utf8))
    try expect(.malformedRecord,"duplicate metadata fields rejected"){_ = try f.vault.load(f.scope)}
}

@main
private enum VaultChecks {
    static func main() throws {
        try basicIsolationAndIdempotency()
        try failuresBeforeAndAfterAtomicWrite()
        try twoInstancesCannotBothWinCAS()
        try signOutSurvivesPendingWriteAndRestart()
        try signOutAfterReadyCASAndLostJournalReply()
        try corruptedRecordsNeverBecomeEmpty()
        try cancelLoginBeforeInitialCASCanRecoverWithoutLostFlowMemory()
        print("PASS: 7 synthetic credential-vault scenarios; no Keychain, file-lock, native app or network operations")
    }
}
