import Foundation
import CryptoKit
import Security

private enum CheckFailure: Error { case failed(String) }
private func check(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try value() else { throw CheckFailure.failed(message) }
}
private func expect(_ error: NexusImmutableObjectError, _ body: () throws -> Void) throws {
    do { try body(); throw CheckFailure.failed("Expected safe error") }
    catch let actual as NexusImmutableObjectError { try check(actual == error, "Wrong safe error") }
}
private let qaGroup = "5X26MR9G79.com.nexuscorp.qa.authobjects.20261109"
private func hash(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
private func reference(_ bytes: Data, selector: String = "authobj-v1:" + String(repeating: "a", count: 64)) throws -> NexusImmutableObjectReference {
    try NexusImmutableObjectReference(service: NexusImmutableObjectReference.service, selector: selector,
        payloadHash: hash(bytes), payloadLength: UInt64(bytes.count))
}

/// Fake is the only Security API constructed by this test executable.
private final class FakeSecurity: NexusImmutableSecurityAPI, @unchecked Sendable {
    enum Fault: Sendable {
        case none, failBeforeAdd, commitLoseReply, commitMissingRead, commitUnreadable,
             successWithoutStore, duplicateWithoutStore, malformedRead, wrongRead, delayedAdd
    }
    private let lock = NSLock()
    private var records: [String: [String: Any]] = [:]
    private var delayed: [(String, [String: Any])] = []
    private var next: Fault = .none
    private var nextRead: NexusImmutableSecurityRead?
    private var addRequests: [[String: Any]] = []
    private var readRequests: [[String: Any]] = []

    func inject(_ fault: Fault) { lock.lock(); defer { lock.unlock() }; next = fault }
    func injectRead(_ read: NexusImmutableSecurityRead) { lock.lock(); defer { lock.unlock() }; nextRead = read }
    func completeDelayed() {
        lock.lock(); defer { lock.unlock() }
        for (key, bytes) in delayed where records[key] == nil { records[key] = bytes }
        delayed.removeAll()
    }
    private func key(_ request: [String: Any]) -> String {
        [kSecClass as String, kSecAttrService as String, kSecAttrAccessGroup as String, kSecAttrAccount as String]
            .map { request[$0] as? String ?? "invalid" }.joined(separator: "\0")
    }
    func installForeign(reference: NexusImmutableObjectReference, bytes: Data,
                        mutate: (inout [String: Any]) -> Void = { _ in }) {
        lock.lock(); defer { lock.unlock() }
        var attributes: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: NexusImmutableObjectReference.service,
            kSecAttrAccessGroup as String: qaGroup, kSecAttrAccount as String: reference.selector,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false, kSecValueData as String: bytes]
        let key = key(attributes)
        mutate(&attributes)
        records[key] = attributes
    }
    func injectBytes(_ bytes: Data, reference: NexusImmutableObjectReference) {
        let attributes: [String: Any] = [kSecAttrService as String: NexusImmutableObjectReference.service,
            kSecAttrAccessGroup as String: qaGroup, kSecAttrAccount as String: reference.selector,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false, kSecValueData as String: bytes]
        injectRead(.decode(status: errSecSuccess, result: attributes as CFDictionary))
    }
    func add(_ attributes: [String: Any]) -> OSStatus {
        lock.lock(); defer { lock.unlock() }
        addRequests.append(attributes)
        let fault = next; next = .none
        guard attributes[kSecValueData as String] is Data else { return errSecParam }
        let key = key(attributes)
        if fault == .failBeforeAdd { return errSecNotAvailable }
        if fault == .successWithoutStore { return errSecSuccess }
        if fault == .duplicateWithoutStore { return errSecDuplicateItem }
        if fault == .delayedAdd { delayed.append((key, attributes)); return errSecNotAvailable }
        if records[key] != nil { return errSecDuplicateItem }
        records[key] = attributes
        switch fault {
        case .commitMissingRead: nextRead = .missing
        case .commitUnreadable: nextRead = .failure(errSecInteractionNotAllowed)
        case .malformedRead: nextRead = .malformed
        case .wrongRead:
            var wrong = attributes
            wrong[kSecValueData as String] = Data("different".utf8)
            nextRead = .decode(status: errSecSuccess, result: wrong as CFDictionary)
        default: break
        }
        return fault == .commitLoseReply ? errSecNotAvailable : errSecSuccess
    }
    func copyMatching(_ query: [String: Any]) -> NexusImmutableSecurityRead {
        lock.lock(); defer { lock.unlock() }
        readRequests.append(query)
        if let read = nextRead { nextRead = nil; return read }
        return records[key(query)].map { .decode(status: errSecSuccess, result: $0 as CFDictionary) } ?? .missing
    }
    func counts() -> (adds: Int, reads: Int, objects: Int) {
        lock.lock(); defer { lock.unlock() }
        return (addRequests.count, readRequests.count, records.count)
    }
    func bytes() -> [Data] { lock.lock(); defer { lock.unlock() }; return records.values.compactMap { $0[kSecValueData as String] as? Data } }
    func validateQueries(expectedGroup: String = qaGroup, expectedSelector: String? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        for (request, adding) in addRequests.map({ ($0, true) }) + readRequests.map({ ($0, false) }) {
            try check(request[kSecClass as String] as? String == kSecClassGenericPassword as String, "Exact class")
            try check(request[kSecAttrService as String] as? String == NexusImmutableObjectReference.service, "Exact new service")
            try check(request[kSecAttrAccessGroup as String] as? String == expectedGroup, "Exact group")
            try check((request[kSecAttrAccount as String] as? String)?.hasPrefix("authobj-v1:") == true, "Exact selector")
            if let expectedSelector {
                try check(request[kSecAttrAccount as String] as? String == expectedSelector, "Exact Rust selector, not just prefix")
            }
            try check(request[kSecAttrSynchronizable as String] as? Bool == false, "No synchronization")
            #if os(macOS)
            try check(request[kSecUseDataProtectionKeychain as String] as? Bool == true, "Data protection Keychain")
            #endif
            if adding {
                try check(request[kSecAttrAccessible as String] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String, "Fixed accessibility")
                try check(request[kSecMatchLimit as String] == nil && request[kSecReturnData as String] == nil, "No lookup modifiers on add")
            } else {
                try check(request[kSecMatchLimit as String] as? String == kSecMatchLimitOne as String, "Single item only")
                try check(request[kSecReturnData as String] as? Bool == true, "Actual data requested")
                try check(request[kSecReturnAttributes as String] as? Bool == true, "Actual attributes requested")
                try check(request[kSecValueData as String] == nil && request[kSecAttrAccessible as String] == nil, "Read cannot mutate")
            }
            var allowed = Set([kSecClass as String, kSecAttrService as String, kSecAttrAccount as String,
                kSecAttrAccessGroup as String, kSecAttrSynchronizable as String])
            #if os(macOS)
            allowed.insert(kSecUseDataProtectionKeychain as String)
            #endif
            allowed.formUnion(adding ? [kSecValueData as String, kSecAttrAccessible as String] : [kSecReturnData as String, kSecReturnAttributes as String, kSecMatchLimit as String])
            try check(Set(request.keys) == allowed, "No broad or unknown query options")
        }
    }
}
private func store(_ fake: FakeSecurity, group: String = qaGroup) throws -> NexusImmutableAuthObjects {
    NexusImmutableAuthObjects(backing: try NexusImmutableKeychainObjects(accessGroup: group, security: fake))
}
private struct Vector: Decodable {
    let service: String
    let selector: String
    let payload_hex: String
    let payload_length: UInt64
    let payload_sha256: String
}
private func hex(_ text: String) throws -> Data {
    guard text.count % 2 == 0 else { throw CheckFailure.failed("Malformed fixture") }
    var data = Data(); var index = text.startIndex
    while index < text.endIndex {
        let end = text.index(index, offsetBy: 2)
        guard let byte = UInt8(text[index..<end], radix: 16) else { throw CheckFailure.failed("Malformed fixture") }
        data.append(byte); index = end
    }
    return data
}

private func goldenVector(_ path: String) throws {
    let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    let bytes = try hex(vector.payload_hex)
    let reference = try NexusImmutableObjectReference(service: vector.service, selector: vector.selector,
        payloadHash: vector.payload_sha256, payloadLength: vector.payload_length)
    let fake = FakeSecurity(); let objects = try store(fake)
    try check(try objects.read(reference) == nil, "Missing is explicit")
    let put = try NexusImmutableObjectPut(reference: reference, bytes: bytes)
    let readback = try objects.put(put)
    try check(readback.reference.selector == vector.selector && readback.bytesForRust == bytes, "Rust vector exact bytes")
    try check(try objects.put(put).bytesForRust == bytes, "Duplicate actual readback")
    try check(fake.counts().objects == 1 && fake.counts().adds == 2, "Immutable duplicate does not overwrite")
    try fake.validateQueries(expectedSelector: vector.selector)
}
private func invalidReferencesAndInputs() throws {
    let bytes = Data("synthetic".utf8); let valid = try reference(bytes); let fake = FakeSecurity()
    for (service, selector, digest, length) in [
        ("chat.nexus.rust-auth.vault.v1", valid.selector, valid.payloadHash, valid.payloadLength),
        (NexusImmutableObjectReference.service, "*", valid.payloadHash, valid.payloadLength),
        (NexusImmutableObjectReference.service, valid.selector.uppercased(), valid.payloadHash, valid.payloadLength),
        (NexusImmutableObjectReference.service, valid.selector + "0", valid.payloadHash, valid.payloadLength),
        (NexusImmutableObjectReference.service, valid.selector, valid.payloadHash.uppercased(), valid.payloadLength),
        (NexusImmutableObjectReference.service, valid.selector, valid.payloadHash, UInt64(0)),
        (NexusImmutableObjectReference.service, valid.selector, valid.payloadHash, UInt64(524_289)),
        (NexusImmutableObjectReference.service, valid.selector, valid.payloadHash, UInt64.max),
    ] {
        try expect(.invalidReference) { _ = try NexusImmutableObjectReference(service: service, selector: selector, payloadHash: digest, payloadLength: length) }
    }
    try expect(.invalidPayload) { _ = try NexusImmutableObjectPut(reference: valid, bytes: Data()) }
    try expect(.invalidPayload) { _ = try NexusImmutableObjectPut(reference: valid, bytes: Data("different".utf8)) }
    for group in ["", "*", "abc.*", "abc def", "abc\n", String(repeating: "a", count: 256), "группа"] {
        try expect(.invalidAccessGroup) { _ = try NexusImmutableKeychainObjects(accessGroup: group, security: fake) }
    }
    try check(fake.counts().adds == 0 && fake.counts().reads == 0, "Rejected inputs do no I/O")
}
private func exactForeignCollision() throws {
    let bytes = Data("expected".utf8); let ref = try reference(bytes); let fake = FakeSecurity()
    fake.installForeign(reference: ref, bytes: Data("foreign!".utf8))
    let objects = try store(fake)
    try expect(.objectMismatch) { _ = try objects.put(NexusImmutableObjectPut(reference: ref, bytes: bytes)) }
    try check(fake.bytes() == [Data("foreign!".utf8)], "Foreign duplicate is retained, never overwritten")
}
private func lostRepliesAndUnavailableReadback() throws {
    let bytes = Data("synthetic-secret".utf8); let put = try NexusImmutableObjectPut(reference: reference(bytes), bytes: bytes)
    for fault in [FakeSecurity.Fault.failBeforeAdd, .commitMissingRead, .commitUnreadable,
                  .successWithoutStore, .duplicateWithoutStore, .malformedRead] {
        let fake = FakeSecurity(); let objects = try store(fake); fake.inject(fault)
        try expect(.writeOutcomeUnknown) { _ = try objects.put(put) }
        try check(fake.counts().adds == 1 && fake.counts().reads == 1, "One add and one actual read; no blind loop")
        try check(try objects.put(put).bytesForRust == bytes, "Exact retry settles identical object")
        try fake.validateQueries()
    }
    let fake = FakeSecurity(); let objects = try store(fake); fake.inject(.commitLoseReply)
    try check(try objects.put(put).bytesForRust == bytes, "Actual read resolves lost successful reply")
}
private func malformedAndMismatchedReadbacks() throws {
    let bytes = Data("synthetic".utf8); let ref = try reference(bytes); let fake = FakeSecurity(); let objects = try store(fake)
    fake.injectRead(.failure(errSecInteractionNotAllowed))
    try expect(.unavailable(errSecInteractionNotAllowed)) { _ = try objects.read(ref) }
    fake.injectRead(.malformed)
    try expect(.malformedReadback) { _ = try objects.read(ref) }
    for invalid in [Data(), Data(repeating: 0, count: 524_289)] {
        fake.injectBytes(invalid, reference: ref)
        try expect(.malformedReadback) { _ = try objects.read(ref) }
    }
    fake.injectBytes(Data("foreign!".utf8), reference: ref)
    try expect(.objectMismatch) { _ = try objects.read(ref) }
    fake.inject(.wrongRead)
    try expect(.objectMismatch) { _ = try objects.put(NexusImmutableObjectPut(reference: ref, bytes: bytes)) }
    try check(fake.bytes() == [bytes], "No repair after corrupt readback")
}
private func delayedCompletionIsOnlyAnObject() throws {
    let bytes = Data("late-synthetic".utf8); let put = try NexusImmutableObjectPut(reference: reference(bytes), bytes: bytes)
    let fake = FakeSecurity(); let objects = try store(fake); fake.inject(.delayedAdd)
    try expect(.writeOutcomeUnknown) { _ = try objects.put(put) }
    try check(try objects.read(put.reference) == nil, "Missing cannot prove delayed add terminated")
    fake.completeDelayed()
    try check(try objects.read(put.reference)?.bytesForRust == bytes, "Late completion is exact immutable object only")
    try check(fake.counts().adds == 1, "Read-only reconciliation does not retry writes")
}
private func byteBoundAndOpaqueRoundTrip() throws {
    let bytes = Data(repeating: 0xa5, count: 524_288); let ref = try reference(bytes)
    let fake = FakeSecurity(); let objects = try store(fake)
    let readback = try objects.put(NexusImmutableObjectPut(reference: ref, bytes: bytes))
    try check(readback.bytesForRust == bytes && fake.bytes() == [bytes], "Maximum raw bytes without JSON expansion")
    let one = Data([0]); let oneRef = try reference(one, selector: "authobj-v1:" + String(repeating: "b", count: 64))
    try check(try objects.put(NexusImmutableObjectPut(reference: oneRef, bytes: one)).bytesForRust == one, "Binary one-byte payload")
}
private final class Results: @unchecked Sendable {
    private let lock = NSLock(); private var ok = 0; private var mismatch = 0; private var other = 0
    func record(_ error: Error?) {
        lock.lock(); defer { lock.unlock() }
        if error == nil { ok += 1 }
        else if error as? NexusImmutableObjectError == .objectMismatch { mismatch += 1 }
        else { other += 1 }
    }
    func counts() -> (Int, Int, Int) { lock.lock(); defer { lock.unlock() }; return (ok, mismatch, other) }
}
private func concurrentIdenticalAndConflictingAdds() throws {
    let bytes = Data("parallel-synthetic".utf8); let put = try NexusImmutableObjectPut(reference: reference(bytes), bytes: bytes)
    let fake = FakeSecurity(); let objects = try store(fake); let results = Results()
    DispatchQueue.concurrentPerform(iterations: 24) { _ in
        do { _ = try objects.put(put); results.record(nil) } catch { results.record(error) }
    }
    let counts = results.counts()
    try check(counts.0 == 24 && counts.1 == 0 && counts.2 == 0 && fake.counts().objects == 1, "Concurrent identical add is immutable")
    let otherBytes = Data("conflict".utf8); let alternate = try NexusImmutableObjectPut(reference: reference(otherBytes), bytes: otherBytes)
    let collisionFake = FakeSecurity(); let collisionStore = try store(collisionFake); let collisions = Results()
    DispatchQueue.concurrentPerform(iterations: 2) { index in
        do { _ = try collisionStore.put(index == 0 ? put : alternate); collisions.record(nil) } catch { collisions.record(error) }
    }
    let c = collisions.counts()
    try check(c.0 == 1 && c.1 == 1 && c.2 == 0 && collisionFake.counts().objects == 1, "Same selector different bytes never overwrite")
}
private func diagnosticRedactionAndGroupIsolation() throws {
    let bytes = Data("synthetic-private-marker".utf8); let put = try NexusImmutableObjectPut(reference: reference(bytes), bytes: bytes)
    let fake = FakeSecurity(); let first = try store(fake); let second = try store(fake, group: qaGroup + ".other")
    let readback = try first.put(put)
    try check(try second.read(put.reference) == nil, "Different exact group isolated")
    _ = try second.put(put)
    try check(fake.counts().objects == 2, "Independent group creates independent object")
    let diagnostic = "\(put) \(put.reference) \(readback) \(String(reflecting: put)) \(String(reflecting: readback))"
    for forbidden in [String(decoding: bytes, as: UTF8.self), put.reference.selector, put.reference.payloadHash] {
        try check(!diagnostic.contains(forbidden), "Diagnostics redact payload and selectors")
    }
}

private func wrongActualAttributesFailClosedWithoutRepair() throws {
    let bytes = Data("same-synthetic-bytes".utf8); let ref = try reference(bytes)
    let put = try NexusImmutableObjectPut(reference: ref, bytes: bytes)
    let cases: [(String, Any)] = [
        (kSecAttrAccessible as String, kSecAttrAccessibleAfterFirstUnlock),
        (kSecAttrAccessible as String, kSecAttrAccessibleWhenUnlockedThisDeviceOnly),
        (kSecAttrAccessible as String, "unknown-protection"),
        (kSecAttrService as String, "chat.nexus.rust-auth.vault.v1"),
        (kSecAttrAccount as String, "authobj-v1:" + String(repeating: "b", count: 64)),
        (kSecAttrAccessGroup as String, qaGroup + ".other"),
        (kSecAttrSynchronizable as String, true),
    ]
    for (key, value) in cases {
        let fake = FakeSecurity(); let objects = try store(fake)
        fake.installForeign(reference: ref, bytes: bytes) { $0[key] = value }
        try expect(.objectMismatch) { _ = try objects.read(ref) }
        // Identical bytes/duplicate status cannot bless invalid protection.
        try expect(.writeOutcomeUnknown) { _ = try objects.put(put) }
        try check(fake.counts().adds == 1 && fake.counts().reads == 2 && fake.counts().objects == 1,
                  "No query widening, repair, overwrite or retry on metadata mismatch")
        try check(fake.bytes() == [bytes], "Retain existing record even when its metadata is rejected")
        try fake.validateQueries()
    }
}

private func missingAndMalformedActualAttributesFailClosed() throws {
    let bytes = Data("typed-synthetic".utf8); let ref = try reference(bytes)
    let put = try NexusImmutableObjectPut(reference: ref, bytes: bytes)
    let keys = [kSecAttrService as String, kSecAttrAccount as String, kSecAttrAccessGroup as String,
                kSecAttrAccessible as String, kSecAttrSynchronizable as String, kSecValueData as String]
    for key in keys {
        for malformed in [false, true] {
            let fake = FakeSecurity(); let objects = try store(fake)
            fake.installForeign(reference: ref, bytes: bytes) {
                if malformed { $0[key] = NSNull() } else { $0.removeValue(forKey: key) }
            }
            try expect(.malformedReadback) { _ = try objects.read(ref) }
            try expect(.writeOutcomeUnknown) { _ = try objects.put(put) }
            try check(fake.counts().adds == 1 && fake.counts().reads == 2 && fake.counts().objects == 1,
                      "Missing metadata is never treated as Missing object or a safe default")
        }
    }
    let wrongTypes: [(String, Any)] = [
        (kSecAttrService as String, NSNumber(value: 1)),
        (kSecAttrAccount as String, Data()),
        (kSecAttrAccessGroup as String, [qaGroup]),
        (kSecAttrAccessible as String, NSNumber(value: 1)),
        (kSecAttrSynchronizable as String, NSNumber(value: 0.0)),
        (kSecAttrSynchronizable as String, "false"),
        (kSecValueData as String, String(decoding: bytes, as: UTF8.self)),
        (kSecValueData as String, [UInt8](bytes)),
    ]
    for (key, value) in wrongTypes {
        let fake = FakeSecurity(); let objects = try store(fake)
        fake.installForeign(reference: ref, bytes: bytes) { $0[key] = value }
        try expect(.malformedReadback) { _ = try objects.read(ref) }
        try expect(.writeOutcomeUnknown) { _ = try objects.put(put) }
    }
}

private func actualDecoderRejectsWrongContainerAndHonorsOSStatus() throws {
    let bytes = Data("decoder-synthetic".utf8); let ref = try reference(bytes)
    let fake = FakeSecurity(); let objects = try store(fake)
    let containers: [CFTypeRef?] = [nil, bytes as CFData, [] as CFArray,
                                   "not-attributes" as CFString, NSNumber(value: 0)]
    for result in containers {
        fake.injectRead(.decode(status: errSecSuccess, result: result))
        try expect(.malformedReadback) { _ = try objects.read(ref) }
    }
    fake.injectRead(.decode(status: errSecItemNotFound, result: nil))
    try check(try objects.read(ref) == nil, "Only actual item-not-found maps to missing")
    for status in [errSecInteractionNotAllowed, errSecNotAvailable, errSecAuthFailed, errSecParam] {
        fake.injectRead(.decode(status: status, result: bytes as CFData))
        try expect(.unavailable(status)) { _ = try objects.read(ref) }
    }
}

private func validActualMetadataAndUnrelatedOSAttributes() throws {
    let bytes = Data("valid-metadata".utf8); let ref = try reference(bytes)
    let fake = FakeSecurity(); let objects = try store(fake)
    fake.installForeign(reference: ref, bytes: bytes) {
        $0[kSecAttrSynchronizable as String] = kCFBooleanFalse
        $0[kSecAttrCreationDate as String] = Date(timeIntervalSince1970: 1)
        $0[kSecAttrModificationDate as String] = Date(timeIntervalSince1970: 2)
    }
    try check(try objects.read(ref)?.bytesForRust == bytes, "Actual CFBoolean false accepted with exact metadata")
    try check(try objects.put(NexusImmutableObjectPut(reference: ref, bytes: bytes)).bytesForRust == bytes,
              "Exact valid duplicate permits readback after metadata checks")
    try fake.validateQueries()
    try check(fake.counts().adds == 1 && fake.counts().reads == 2, "One exact query per read/put; no second audit race")
}

private func actualOSIntegralNumberFlagsAreStrictlyDecoded() throws {
    let bytes = Data("actual-number-shape".utf8); let ref = try reference(bytes)
    let zero = NSNumber(value: Int64(0)); let one = NSNumber(value: Int64(1))
    try check(CFGetTypeID(zero) == CFNumberGetTypeID() && String(cString: zero.objCType) == "q",
              "Reproduce actual OS q integral zero, not a Boolean fake")
    for number in [zero, NSNumber(value: Int32(0)), NSNumber(value: UInt8(0))] {
        let fake = FakeSecurity(); let objects = try store(fake)
        fake.installForeign(reference: ref, bytes: bytes) { $0[kSecAttrSynchronizable as String] = number }
        try check(try objects.read(ref)?.bytesForRust == bytes, "Integral 0 is actual nonsync metadata")
        try check(try objects.put(NexusImmutableObjectPut(reference: ref, bytes: bytes)).bytesForRust == bytes,
                  "Integral 0 duplicate readback validates all remaining metadata")
        try fake.validateQueries()
    }
    for number in [one, NSNumber(value: Int32(1))] {
        let fake = FakeSecurity(); let objects = try store(fake)
        fake.installForeign(reference: ref, bytes: bytes) { $0[kSecAttrSynchronizable as String] = number }
        try expect(.objectMismatch) { _ = try objects.read(ref) }
        try expect(.writeOutcomeUnknown) { _ = try objects.put(NexusImmutableObjectPut(reference: ref, bytes: bytes)) }
    }
    for number in [NSNumber(value: Int64(-1)), NSNumber(value: Int64(2)), NSNumber(value: Int64.max),
                   NSNumber(value: UInt64.max), NSNumber(value: 0.0), NSNumber(value: -0.0), NSNumber(value: 1.0),
                   NSNumber(value: 0.5), NSNumber(value: Double.nan), NSNumber(value: Double.infinity)] {
        let fake = FakeSecurity(); let objects = try store(fake)
        fake.installForeign(reference: ref, bytes: bytes) { $0[kSecAttrSynchronizable as String] = number }
        try expect(.malformedReadback) { _ = try objects.read(ref) }
        try expect(.writeOutcomeUnknown) { _ = try objects.put(NexusImmutableObjectPut(reference: ref, bytes: bytes)) }
    }
}

private func securityAccessibilityEvidenceMapping() throws {
    // Regression for the separately retained OS-fixture validator failure.
    // Referencing SDK constants is not a Keychain read/write operation.
    try check(kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String == "cku", "ThisDeviceOnly evidence must be cku")
    try check(kSecAttrAccessibleAfterFirstUnlock as String == "ck", "ck has no ThisDeviceOnly restriction")
    try check(kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly != kSecAttrAccessibleAfterFirstUnlock,
              "Do not weaken the accessibility class in external evidence validation")
}

@main private struct Main {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { throw CheckFailure.failed("Expected Rust golden vector path") }
        try goldenVector(CommandLine.arguments[1]); print("PASS Rust golden vector and exact query contract")
        try invalidReferencesAndInputs(); print("PASS input validation before I/O")
        try exactForeignCollision(); print("PASS duplicate conflict retains foreign bytes")
        try lostRepliesAndUnavailableReadback(); print("PASS lost replies, unknown outcomes and exact retries")
        try malformedAndMismatchedReadbacks(); print("PASS malformed, unavailable and mismatched readback")
        try delayedCompletionIsOnlyAnObject(); print("PASS delayed completion remains object-only")
        try byteBoundAndOpaqueRoundTrip(); print("PASS 1-byte and 512-KiB opaque bounds")
        try concurrentIdenticalAndConflictingAdds(); print("PASS concurrent immutable add and collision")
        try diagnosticRedactionAndGroupIsolation(); print("PASS redaction and exact access-group isolation")
        try wrongActualAttributesFailClosedWithoutRepair(); print("PASS 7 protection/scope/sync mismatches including ck with identical bytes")
        try missingAndMalformedActualAttributesFailClosed(); print("PASS 12 missing/null and 8 wrong-type metadata cases")
        try actualDecoderRejectsWrongContainerAndHonorsOSStatus(); print("PASS actual decoder container/status handling")
        try validActualMetadataAndUnrelatedOSAttributes(); print("PASS exact metadata and CFBoolean with benign OS attributes")
        try actualOSIntegralNumberFlagsAreStrictlyDecoded(); print("PASS actual OS q0; integral 1 rejected; float and non-flag numbers malformed")
        try securityAccessibilityEvidenceMapping(); print("PASS Security accessibility evidence mapping rejects ck downgrade")
        print("PASS 15 check groups; injected Security API only; zero real Keychain or backend calls")
    }
}
