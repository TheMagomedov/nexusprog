import Foundation
import NexusRustC

/// Catalog bootstrap only. This type has no authenticated account/UI capability.
public enum NexusCatalogStorageError: Error, Sendable, Equatable {
    case invalidInput, invalidResponse, transportOutcomeUnknown, closed
    case reconciliationRequired, objectOutcomeUnknown, objectMissing
    case rejected(String)
}
public struct NexusCatalogReceipt: Sendable, Equatable {
    public let handle: UInt64
    public let operationID: [UInt8]
    public let sequence: UInt64
    public var accountReady: Bool { false }
    fileprivate init(_ value: WirePublication) throws {
        guard value.kind == "catalog_committed", value.account_ready == false,
              let handle = value.receipt_handle, handle > 0,
              let operation = value.operation_id, operation.count == 16,
              let sequence = value.commit_sequence, sequence > 0 else {
            throw NexusCatalogStorageError.invalidResponse
        }
        self.handle = handle; operationID = operation; self.sequence = sequence
    }
}
protocol NexusCatalogTransport: Sendable { func invoke(_ request: Data) throws -> Data }
struct NexusCatalogCABI: NexusCatalogTransport {
    func invoke(_ request: Data) throws -> Data {
        guard !request.isEmpty, request.count <= wireLimit else { throw NexusCatalogStorageError.invalidInput }
        let response = request.withUnsafeBytes { nexus_bridge_call($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard response != 0 else { throw NexusCatalogStorageError.transportOutcomeUnknown }
        defer { _ = nexus_bridge_response_release(response) }
        let size = nexus_bridge_response_size(response)
        guard size > 0, size <= wireLimit else { throw NexusCatalogStorageError.transportOutcomeUnknown }
        var bytes = Data(count: size)
        let result = bytes.withUnsafeMutableBytes { nexus_bridge_response_copy(response, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard result == 0 else { throw NexusCatalogStorageError.transportOutcomeUnknown }
        return bytes
    }
}
private let wireLimit = 3 * 1024 * 1024
private struct Frame: Encodable { let version = 1; let command: Command }
private struct Command: Encodable {
    let op: String
    var owner: [UInt8]?; var path: String?; var instance: [UInt8]?
    var session: UInt64?; var action: Action?; var mode: String?
}
private struct Action: Encodable {
    let action: String
    var operation_id: [UInt8]?; var effect_id: UInt64?
    var actual_selector: String?; var bytes: [UInt8]?
    var receipt_handle: UInt64?
    var head: String?
    var revision: UInt64?
    var switch_generation: UInt64?
    var account: String?
    var read_id: UInt64?
    enum CodingKeys: String, CodingKey { case action, operation_id, effect_id, actual_selector, bytes, receipt_handle, head, revision, switch_generation, account, read_id }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(action, forKey: .action)
        try c.encodeIfPresent(operation_id, forKey: .operation_id)
        try c.encodeIfPresent(effect_id, forKey: .effect_id)
        try c.encodeIfPresent(actual_selector, forKey: .actual_selector)
        try c.encodeIfPresent(receipt_handle, forKey: .receipt_handle)
        try c.encodeIfPresent(head, forKey: .head)
        try c.encodeIfPresent(revision, forKey: .revision)
        try c.encodeIfPresent(switch_generation, forKey: .switch_generation)
        try c.encodeIfPresent(account, forKey: .account)
        try c.encodeIfPresent(read_id, forKey: .read_id)
        if ["object_readback", "current_catalog_readback", "selected_credential_reference", "selected_credential_readback"].contains(action) {
            try c.encode(bytes, forKey: .bytes)
        }
    }
}
private struct AnyKey: CodingKey { let stringValue: String; var intValue: Int? { nil }; init?(stringValue: String) {self.stringValue = stringValue}; init?(intValue: Int) {return nil} }
private func keys(_ decoder: Decoder, _ expected: Set<String>) throws {
    guard Set(try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue)) == expected else { throw NexusCatalogStorageError.invalidResponse }
}
private struct WireReference: Decodable {
    let service, selector, payload_hash: String
    let payload_length: UInt64
    enum CodingKeys: String, CodingKey { case service, selector, payload_hash, payload_length }
    init(from decoder: Decoder) throws {
        try keys(decoder, ["service","selector","payload_hash","payload_length"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        service = try c.decode(String.self, forKey: .service); selector = try c.decode(String.self, forKey: .selector)
        payload_hash = try c.decode(String.self, forKey: .payload_hash); payload_length = try c.decode(UInt64.self, forKey: .payload_length)
    }
    func reference() throws -> NexusImmutableObjectReference {
        try NexusImmutableObjectReference(service: service, selector: selector, payloadHash: payload_hash, payloadLength: payload_length)
    }
}
private struct CatalogQuery<Value: Decodable>: Decodable {
    let session: UInt64
    let value: Value
    enum CodingKeys: String, CodingKey { case session, value, capability, account_ready }
    init(from decoder: Decoder) throws {
        try keys(decoder, ["session", "value", "capability", "account_ready"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        session = try c.decode(UInt64.self, forKey: .session)
        guard try c.decode(String.self, forKey: .capability) == "catalog_only",
              try !c.decode(Bool.self, forKey: .account_ready) else { throw NexusCatalogStorageError.invalidResponse }
        value = try c.decode(Value.self, forKey: .value)
    }
}
private struct CatalogHead: Decodable {
    let head: String
    let reference: WireReference
    enum CodingKeys: String, CodingKey { case head, reference }
    init(from decoder: Decoder) throws {
        try keys(decoder, ["head", "reference"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        head = try c.decode(String.self, forKey: .head)
        reference = try c.decode(WireReference.self, forKey: .reference)
        guard head.utf8.count == 64, head.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw NexusCatalogStorageError.invalidResponse
        }
    }
}
private struct CredentialRead: Decodable {
    let readID: UInt64
    let reference: WireReference
    enum CodingKeys: String, CodingKey { case readID = "read_id", reference }
    init(from decoder: Decoder) throws {
        try keys(decoder, ["read_id", "reference"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        readID = try c.decode(UInt64.self, forKey: .readID)
        reference = try c.decode(WireReference.self, forKey: .reference)
        guard readID > 0 else { throw NexusCatalogStorageError.invalidResponse }
    }
}

private struct VerifiedLocalCredential: Decodable {
    enum CodingKeys: String, CodingKey { case verified = "local_credential_verified" }
    init(from decoder: Decoder) throws {
        try keys(decoder, ["local_credential_verified"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(Bool.self, forKey: .verified) else { throw NexusCatalogStorageError.invalidResponse }
    }
}

/// Stored account choices for startup. Authentication and credential validation are separate steps.
public struct NexusStoredAccounts: Sendable, Equatable, Decodable {
    public let revision, switchGeneration: UInt64
    public let accounts: [String]
    public let activeAccount: String?
    public let hasReservation: Bool
    enum CodingKeys: String, CodingKey {
        case revision, accounts, switchGeneration = "switch_generation", activeAccount = "active_account", hasReservation = "has_reservation"
    }
    public init(from decoder: Decoder) throws {
        try keys(decoder, ["revision", "accounts", "switch_generation", "active_account", "has_reservation"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = try c.decode(UInt64.self, forKey: .revision)
        switchGeneration = try c.decode(UInt64.self, forKey: .switchGeneration)
        activeAccount = try c.decodeIfPresent(String.self, forKey: .activeAccount)
        accounts = try c.decode([String].self, forKey: .accounts)
        hasReservation = try c.decode(Bool.self, forKey: .hasReservation)
        guard accounts.count <= 64, Set(accounts).count == accounts.count,
              accounts.allSatisfy({ UUID(uuidString: $0)?.uuidString.lowercased() == $0 }),
              activeAccount.map(accounts.contains) ?? true else { throw NexusCatalogStorageError.invalidResponse }
    }
}
private struct WireEffect: Decodable {
    let effect_id: UInt64; let kind: String; let reference: WireReference; let bytes: [UInt8]?
    enum CodingKeys: String, CodingKey { case effect_id, kind, reference, bytes }
    init(from decoder: Decoder) throws {
        try keys(decoder, ["effect_id","kind","reference","bytes"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        effect_id = try c.decode(UInt64.self, forKey: .effect_id); kind = try c.decode(String.self, forKey: .kind)
        reference = try c.decode(WireReference.self, forKey: .reference); bytes = try c.decodeIfPresent([UInt8].self, forKey: .bytes)
        guard effect_id > 0, (kind == "immutable_read" && bytes == nil) || (kind == "immutable_put" && bytes != nil) else { throw NexusCatalogStorageError.invalidResponse }
        let ref = try reference.reference()
        if let bytes { _ = try NexusImmutableObjectPut(reference: ref, bytes: Data(bytes)) }
    }
}
fileprivate struct WirePublication: Decodable {
    let kind: String; let account_ready: Bool
    let receipt_handle: UInt64?; let operation_id: [UInt8]?; let commit_sequence: UInt64?
    enum CodingKeys: String, CodingKey { case kind, account_ready, receipt_handle, operation_id, commit_sequence }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        try keys(decoder, kind == "catalog_committed" ? ["kind","account_ready","receipt_handle","operation_id","commit_sequence"] : ["kind","account_ready"])
        account_ready = try c.decode(Bool.self, forKey: .account_ready)
        receipt_handle = try c.decodeIfPresent(UInt64.self, forKey: .receipt_handle)
        operation_id = try c.decodeIfPresent([UInt8].self, forKey: .operation_id)
        commit_sequence = try c.decodeIfPresent(UInt64.self, forKey: .commit_sequence)
        guard !account_ready, ["catalog_committed","historical_commit"].contains(kind) else { throw NexusCatalogStorageError.invalidResponse }
    }
}
private struct WireResult: Decodable {
    let session: UInt64?; let capability: String?; let owner_state: String?; let failure_code: String?
    let effect: WireEffect?; let publication: WirePublication?; let closed: Bool?
    enum CodingKeys: String, CodingKey { case session, capability, owner_state, failure_code, effect, publication, closed }
    init(from decoder: Decoder) throws {
        let present = Set(try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue))
        guard present == ["session","owner_state","failure_code","capability","effect","publication"] || present == ["session","capability","effect","publication"] || present == ["closed","owner_state"] else { throw NexusCatalogStorageError.invalidResponse }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        session = try c.decodeIfPresent(UInt64.self, forKey: .session); capability = try c.decodeIfPresent(String.self, forKey: .capability)
        owner_state = try c.decodeIfPresent(String.self, forKey: .owner_state); failure_code = try c.decodeIfPresent(String.self, forKey: .failure_code)
        effect = try c.decodeIfPresent(WireEffect.self, forKey: .effect); publication = try c.decodeIfPresent(WirePublication.self, forKey: .publication); closed = try c.decodeIfPresent(Bool.self, forKey: .closed)
    }
}
/// Validates a complete owner lookup/open result before exposing its handle.
/// The request binds owner/path/instance/mode in Rust; this validates the returned
/// state. A malformed successful reply must never become a Close target.
private enum CatalogOwnerState {
    case live(UInt64), closed, failed(String)
    init(_ result: WireResult, capability: String) throws {
        guard result.capability == capability, result.effect == nil,
              result.publication == nil, result.closed == nil else {
            throw NexusCatalogStorageError.invalidResponse
        }
        switch result.owner_state {
        case "live":
            guard let session = result.session, session > 0, result.failure_code == nil else {
                throw NexusCatalogStorageError.invalidResponse
            }
            self = .live(session)
        case "closed":
            guard result.session == nil, result.failure_code == nil else {
                throw NexusCatalogStorageError.invalidResponse
            }
            self = .closed
        case "failed":
            guard result.session == nil, let code = result.failure_code, !code.isEmpty else {
                throw NexusCatalogStorageError.invalidResponse
            }
            self = .failed(code)
        default: throw NexusCatalogStorageError.invalidResponse
        }
    }
}
private struct WireEnvelope<Result: Decodable>: Decodable {
    struct Failure: Decodable {
        let code: String; let reload_required: Bool; let message: String?
        enum CodingKeys: String, CodingKey { case code, reload_required, message }
        init(from decoder: Decoder) throws {
            let present = Set(try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue))
            guard present == ["code","reload_required"] || present == ["code","reload_required","message"] else { throw NexusCatalogStorageError.invalidResponse }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            code = try c.decode(String.self,forKey:.code); reload_required = try c.decode(Bool.self,forKey:.reload_required); message = try c.decodeIfPresent(String.self,forKey:.message)
        }
    }
    let version: Int; let ok: Bool; let result: Result?; let error: Failure?
    enum CodingKeys: String, CodingKey { case version, ok, result, error }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self,forKey:.version); ok = try c.decode(Bool.self,forKey:.ok)
        try keys(decoder, ok ? ["version","ok","result"] : ["version","ok","error"])
        result = try c.decodeIfPresent(Result.self,forKey:.result); error = try c.decodeIfPresent(Failure.self,forKey:.error)
    }
}

private func decodeCatalogEnvelope<R: Decodable>(_ bytes: Data, as: R.Type) throws -> WireEnvelope<R> {
    guard !bytes.isEmpty, bytes.count <= wireLimit else { throw NexusCatalogStorageError.invalidResponse }
    var scanner = CatalogWireScanner(bytes:Array(bytes)); try scanner.validate()
    let reply = try JSONDecoder().decode(WireEnvelope<R>.self,from:bytes)
    guard reply.version == 1, reply.ok ? reply.result != nil && reply.error == nil : reply.error != nil && reply.result == nil else { throw NexusCatalogStorageError.invalidResponse }
    return reply
}

/// State and all blocking C/secure-object work are confined to one serial queue.
/// Cancellation after submission does not discard a potentially committed result.
/// owner is an idempotency nonce, never account authentication. Explicit close
/// releases the exclusive cooperative lifetime lease; it does not delete data.
public final class NexusAuthCatalogStorage: @unchecked Sendable {
    public enum Mode: String, Sendable {
        case create, existing
        case reserveInstallation = "reserve_installation"

        fileprivate var openOperation: String {
            switch self {
            case .create: return "server_auth_storage_create"
            case .existing: return "server_auth_storage_open"
            case .reserveInstallation: return "server_auth_storage_reserve_installation"
            }
        }
        fileprivate var capability: String {
            self == .reserveInstallation ? "installation_reservation" : "catalog_only"
        }
    }
    private let mode: Mode
    private let queue = DispatchQueue(label: "chat.nexus.auth-catalog-storage", qos: .userInitiated)
    private let transport: any NexusCatalogTransport
    private let objects: NexusImmutableAuthObjects
    private let opening: Command
    private var handle: UInt64?
    private var didAttemptOpen = false
    private var isClosed = false
    private var needsReconciliation = false
    public convenience init(path: String, instance: [UInt8], owner: [UInt8], mode: Mode, objects: NexusImmutableAuthObjects) throws {
        try self.init(path:path, instance:instance, owner:owner, mode:mode, objects:objects, transport:NexusCatalogCABI())
    }
    init(path: String, instance: [UInt8], owner: [UInt8], mode: Mode, objects: NexusImmutableAuthObjects, transport: any NexusCatalogTransport) throws {
        guard path.utf8.count <= 4096, path.hasPrefix("/"), instance.count == 32, instance.contains(where:{$0 != 0}), owner.count == 16, owner.contains(where:{$0 != 0}) else { throw NexusCatalogStorageError.invalidInput }
        self.mode = mode
        opening = Command(op:mode.openOperation, owner:owner, path:path, instance:instance)
        self.objects = objects; self.transport = transport
    }
    private func perform<T: Sendable>(readOnly: Bool = false, _ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do { continuation.resume(returning:try body()) }
                catch {
                    switch error {
                    case NexusCatalogStorageError.invalidResponse, NexusCatalogStorageError.transportOutcomeUnknown,
                         NexusCatalogStorageError.rejected("auth_storage_commit_outcome_unknown"),
                         NexusCatalogStorageError.rejected("auth_storage_open_outcome_unknown"):
                        if !readOnly { needsReconciliation = true }
                    default: break
                    }
                    continuation.resume(throwing:error)
                }
            }
        }
    }
    private func invoke<R: Decodable>(_ command: Command, decoding: R.Type) throws -> R {
        let bytes: Data
        do { bytes = try transport.invoke(JSONEncoder().encode(Frame(command: command))) }
        catch { throw NexusCatalogStorageError.transportOutcomeUnknown }
        let reply: WireEnvelope<R>
        do { reply = try decodeCatalogEnvelope(bytes, as: R.self) }
        catch { throw NexusCatalogStorageError.invalidResponse }
        if let result = reply.result { return result }
        throw NexusCatalogStorageError.rejected(reply.error!.code)
    }
    private func invoke(_ command: Command) throws -> WireResult {
        try invoke(command, decoding: WireResult.self)
    }
    private var lookupCommand: Command {
        Command(op:"server_auth_storage_lookup", owner:opening.owner, path:opening.path, instance:opening.instance, mode:mode.rawValue)
    }
    public func open() async throws {
        try await perform { [self] in
            guard !isClosed else { throw NexusCatalogStorageError.closed }
            if handle != nil { return }
            var result: WireResult?
            if didAttemptOpen {
                do { result = try invoke(lookupCommand) }
                catch NexusCatalogStorageError.rejected("auth_storage_owner_unknown") { /* same process never admitted this nonce */ }
            }
            if result == nil { didAttemptOpen = true; result = try invoke(opening) }
            guard let result else { throw NexusCatalogStorageError.invalidResponse }
            switch try CatalogOwnerState(result, capability: mode.capability) {
            case .closed: isClosed = true; throw NexusCatalogStorageError.closed
            case .failed(let code): throw NexusCatalogStorageError.rejected(code)
            case .live(let id): handle = id; needsReconciliation = false
            }
        }
    }
    private func call(_ action: Action) throws -> WireResult {
        guard !isClosed, let handle else { throw NexusCatalogStorageError.closed }
        let result = try invoke(Command(op:"server_auth_storage_call", session:handle, action:action))
        guard result.session == handle, result.capability == "catalog_only", result.owner_state == nil, result.closed == nil else { needsReconciliation = true; throw NexusCatalogStorageError.invalidResponse }
        return result
    }
    private func query<R: Decodable>(_ action: Action, expecting: R.Type) throws -> R {
        guard !isClosed, let handle else { throw NexusCatalogStorageError.closed }
        let command = Command(op: "server_auth_storage_call", session: handle, action: action)
        let result = try invoke(command, decoding: CatalogQuery<R>.self)
        guard result.session == handle else { throw NexusCatalogStorageError.invalidResponse }
        return result.value
    }
    /// Reads the latest catalog at its SQL head. Retrying starts a fresh read.
    public func readCurrentCatalog() async throws -> NexusStoredAccounts {
        try await currentCatalogWithHead().snapshot
    }
    private func immutableRead(_ wire: WireReference) throws -> NexusImmutableObjectReadback {
        let reference = try wire.reference()
        let read: NexusImmutableObjectReadback?
        do { read = try objects.read(reference) }
        catch { throw NexusCatalogStorageError.objectOutcomeUnknown }
        guard let read else { throw NexusCatalogStorageError.objectMissing }
        guard read.reference == reference else { throw NexusCatalogStorageError.invalidResponse }
        return read
    }
    func currentCatalogWithHead() async throws -> (head: String, snapshot: NexusStoredAccounts) {
        try await perform(readOnly: true) { [self] in
            let current = try query(Action(action: "current_catalog_reference"), expecting: CatalogHead.self)
            let read = try immutableRead(current.reference)
            let snapshot = try query(Action(action: "current_catalog_readback", actual_selector: read.reference.selector,
                                            bytes: Array(read.bytesForRust), head: current.head), expecting: NexusStoredAccounts.self)
            return (current.head, snapshot)
        }
    }
    func verifySelection(account: String, head: String, revision: UInt64, switchGeneration: UInt64) async throws {
        try await perform(readOnly: true) { [self] in
            let current = try query(Action(action: "current_catalog_reference"), expecting: CatalogHead.self)
            guard current.head == head else { throw NexusCatalogStorageError.reconciliationRequired }
            let catalog = try immutableRead(current.reference)
            let selected = try query(Action(action: "selected_credential_reference", actual_selector: catalog.reference.selector,
                                            bytes: Array(catalog.bytesForRust), head: head, revision: revision,
                                            switch_generation: switchGeneration, account: account), expecting: CredentialRead.self)
            let credential = try immutableRead(selected.reference)
            _ = try query(Action(action: "selected_credential_readback", actual_selector: credential.reference.selector,
                                 bytes: Array(credential.bytesForRust), read_id: selected.readID), expecting: VerifiedLocalCredential.self)
        }
    }
    public func prepareCatalog(operationID: [UInt8]) async throws {
        try await perform { [self] in
            guard operationID.count == 16, operationID.contains(where:{$0 != 0}) else { throw NexusCatalogStorageError.invalidInput }
            guard !needsReconciliation else { throw NexusCatalogStorageError.reconciliationRequired }
            let result = try call(Action(action:"prepare_catalog",operation_id:operationID))
            guard result.effect?.kind == "immutable_put", result.publication == nil else { needsReconciliation = true; throw NexusCatalogStorageError.invalidResponse }
        }
    }
    /// Read actual retained effect, or reconstruct the exact durable catalog op.
    /// A lost publish reply is recovered as a Read; this never trusts a Swift ACK.
    public func reconcile() async throws -> Bool {
        try await perform { [self] in
            let result: WireResult
            do { result = try call(Action(action:"effect")) }
            catch NexusCatalogStorageError.rejected("auth_storage_no_effect") { result = try call(Action(action:"recover_catalog")) }
            guard result.publication == nil else { throw NexusCatalogStorageError.invalidResponse }
            needsReconciliation = false
            return result.effect != nil
        }
    }
    public func requestRead() async throws { try await replaceEffect("request_read") }
    public func retryImmutablePut() async throws { try await replaceEffect("retry_put") }
    private func replaceEffect(_ name: String) async throws {
        try await perform { [self] in
            guard !needsReconciliation else { throw NexusCatalogStorageError.reconciliationRequired }
            guard let effect = try call(Action(action:"effect")).effect else { throw NexusCatalogStorageError.invalidResponse }
            let result = try call(Action(action:name,effect_id:effect.effect_id))
            guard let replacement = result.effect, replacement.effect_id != effect.effect_id, replacement.reference.selector == effect.reference.selector, result.publication == nil else { needsReconciliation = true; throw NexusCatalogStorageError.invalidResponse }
        }
    }
    public func executeCurrentEffect() async throws -> NexusCatalogReceipt {
        try await perform { [self] in
            guard !needsReconciliation else { throw NexusCatalogStorageError.reconciliationRequired }
            guard let effect = try call(Action(action:"effect")).effect else { throw NexusCatalogStorageError.invalidResponse }
            let reference = try effect.reference.reference()
            let actual: NexusImmutableObjectReadback?
            do {
                if effect.kind == "immutable_put", let bytes = effect.bytes { actual = try objects.put(NexusImmutableObjectPut(reference:reference, bytes:Data(bytes))) }
                else { actual = try objects.read(reference) }
            } catch { throw NexusCatalogStorageError.objectOutcomeUnknown }
            guard let actual else { throw NexusCatalogStorageError.objectMissing }
            guard actual.reference == reference else { throw NexusCatalogStorageError.invalidResponse }
            let result = try call(Action(action:"object_readback",effect_id:effect.effect_id,actual_selector:actual.reference.selector,bytes:Array(actual.bytesForRust)))
            guard result.effect == nil, let publication = result.publication else { needsReconciliation = true; throw NexusCatalogStorageError.invalidResponse }
            return try NexusCatalogReceipt(publication)
        }
    }
    public func readReceipt(handle: UInt64) async throws -> NexusCatalogReceipt {
        try await perform { [self] in
            let result = try call(Action(action:"catalog_receipt",receipt_handle:handle))
            guard result.effect == nil, let publication = result.publication else { throw NexusCatalogStorageError.invalidResponse }
            return try NexusCatalogReceipt(publication)
        }
    }
    public func close() async throws {
        try await perform { [self] in
            if isClosed { return }
            if handle == nil, didAttemptOpen {
                let lookup = try invoke(lookupCommand)
                switch try CatalogOwnerState(lookup, capability: mode.capability) {
                case .live(let id): handle = id
                case .closed, .failed: break // Rust owns no live session for this nonce.
                }
            }
            if let handle {
                do {
                    let result = try invoke(Command(op:"server_auth_storage_close",session:handle))
                    guard result.closed == true, result.owner_state == "closed" else { throw NexusCatalogStorageError.invalidResponse }
                } catch NexusCatalogStorageError.rejected("session_closed") { }
            }
            handle = nil; isClosed = true
        }
    }
    deinit {
        let transport = transport, lookup = lookupCommand, handle = handle
        let attempted = didAttemptOpen, closed = isClosed, capability = mode.capability
        queue.async {
            guard !closed else { return }
            var target = handle
            if target == nil, attempted,
               let request = try? JSONEncoder().encode(Frame(command:lookup)),
               let bytes = try? transport.invoke(request), let reply = try? decodeCatalogEnvelope(bytes, as: WireResult.self), reply.ok,
               let result = reply.result, let state = try? CatalogOwnerState(result, capability: capability),
               case .live(let session) = state { target = session }
            if let target, let request = try? JSONEncoder().encode(Frame(command:Command(op:"server_auth_storage_close",session:target))) { _ = try? transport.invoke(request) }
        }
    }
}

/// Bounds structural work and rejects duplicate/escaped-equivalent keys before
/// JSONDecoder can coalesce them. UInt64 is decoded directly, never via NSNumber.
private struct CatalogWireScanner {
    let bytes: [UInt8]
    var offset = 0
    mutating func space() { while offset < bytes.count && [9,10,13,32].contains(bytes[offset]) { offset += 1 } }
    mutating func take(_ byte: UInt8) -> Bool {
        space(); guard offset < bytes.count, bytes[offset] == byte else { return false }
        offset += 1; return true
    }
    mutating func string() throws -> Data {
        space(); let start = offset
        guard take(34) else { throw NexusCatalogStorageError.invalidResponse }
        while offset < bytes.count {
            let byte = bytes[offset]; offset += 1
            if byte == 34 { return Data(bytes[start..<offset]) }
            if byte == 92 {
                guard offset < bytes.count else { throw NexusCatalogStorageError.invalidResponse }
                offset += 1
            } else if byte < 32 { throw NexusCatalogStorageError.invalidResponse }
        }
        throw NexusCatalogStorageError.invalidResponse
    }
    mutating func value(depth: Int) throws {
        space(); guard depth <= 12, offset < bytes.count else { throw NexusCatalogStorageError.invalidResponse }
        switch bytes[offset] {
        case 123:
            offset += 1; var keys = Set<String>()
            if take(125) { return }
            repeat {
                let token = try string()
                guard let key = try? JSONDecoder().decode(String.self, from: token), keys.insert(key).inserted,
                      keys.count <= 32, take(58) else { throw NexusCatalogStorageError.invalidResponse }
                try value(depth: depth + 1)
                if take(125) { return }
            } while take(44)
            throw NexusCatalogStorageError.invalidResponse
        case 91:
            offset += 1; var count = 0
            if take(93) { return }
            repeat {
                count += 1; guard count <= 512 * 1024 else { throw NexusCatalogStorageError.invalidResponse }
                try value(depth: depth + 1)
                if take(93) { return }
            } while take(44)
            throw NexusCatalogStorageError.invalidResponse
        case 34: _ = try string()
        default:
            let start = offset
            while offset < bytes.count && ![9,10,13,32,44,93,125].contains(bytes[offset]) { offset += 1 }
            guard offset > start else { throw NexusCatalogStorageError.invalidResponse }
            let token = bytes[start..<offset]
            if !["true", "false", "null"].contains(String(decoding: token, as: UTF8.self)) {
                guard token.count <= 20, token.allSatisfy({ (48...57).contains($0) }),
                      token.count == 1 || token.first != 48 else { throw NexusCatalogStorageError.invalidResponse }
            }
        }
    }
    mutating func validate() throws {
        try value(depth: 0); space()
        guard offset == bytes.count else { throw NexusCatalogStorageError.invalidResponse }
    }
}
